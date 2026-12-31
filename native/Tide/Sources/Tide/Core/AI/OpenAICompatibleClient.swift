import Foundation

private final class RedirectBlockerDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Block unexpected redirects so Bearer credentials are never forwarded elsewhere.
        completionHandler(nil)
    }
}

final class OpenAICompatibleClient: AIClient, @unchecked Sendable {
    private let providersProvider: @Sendable () -> [AIProviderConfig]
    private let apiKeyOverride: (@Sendable (UUID, String) throws -> String?)?
    private let session: URLSession
    private let delegate = RedirectBlockerDelegate()

    init(
        providers: @escaping @Sendable () -> [AIProviderConfig],
        apiKeyOverride: (@Sendable (UUID, String) throws -> String?)? = nil
    ) {
        self.providersProvider = providers
        self.apiKeyOverride = apiKeyOverride

        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    static func ephemeralDraftClient(provider: AIProviderConfig, draftKey: String?) -> OpenAICompatibleClient {
        OpenAICompatibleClient(
            providers: { [provider] },
            apiKeyOverride: { _, _ in draftKey }
        )
    }

    func listModels(for providerID: UUID) async throws -> [ModelDescriptor] {
        let resolved = try resolveConnection(providerID: providerID)
        guard let url = URL(string: "\(resolved.baseURL)/models") else {
            throw AIClientError.invalidBaseURL(resolved.baseURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        if let apiKey = resolved.apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let started = Date()
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AIClientError.invalidResponse
            }
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
            Logger.info("AI listModels status=\(http.statusCode) elapsedMs=\(elapsedMs)")
            try Self.checkHTTPStatus(http)

            let payload = try JSONDecoder().decode(ModelsResponse.self, from: data)
            return payload.data.compactMap { item in
                let id = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { return nil }
                let supportsText = item.supportsTextIO
                guard supportsText else { return nil }
                let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                return ModelDescriptor(id: id, displayName: (name?.isEmpty == false) ? name : nil, supportsText: true)
            }
        } catch let error as AIClientError {
            throw error
        } catch is CancellationError {
            throw AIClientError.cancelled
        } catch let urlError as URLError {
            throw Self.mapURLError(urlError)
        } catch {
            throw AIClientError.invalidResponse
        }
    }

    func complete(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await performComplete(request, continuation: continuation)
                } catch is CancellationError {
                    continuation.finish(throwing: AIClientError.cancelled)
                } catch let error as AIClientError {
                    continuation.finish(throwing: error)
                } catch let urlError as URLError {
                    continuation.finish(throwing: Self.mapURLError(urlError))
                } catch {
                    continuation.finish(throwing: AIClientError.invalidResponse)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func performComplete(
        _ chatRequest: ChatRequest,
        continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
    ) async throws {
        let resolved = try resolveConnection(providerID: chatRequest.providerID)
        guard let url = URL(string: "\(resolved.baseURL)/chat/completions") else {
            throw AIClientError.invalidBaseURL(resolved.baseURL)
        }

        let body = ChatCompletionBody(
            model: chatRequest.modelID,
            stream: chatRequest.stream,
            messages: chatRequest.messages.map { .init(role: $0.role, content: $0.content) },
            streamOptions: chatRequest.stream ? .init(includeUsage: true) : nil
        )

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 30
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey = resolved.apiKey, !apiKey.isEmpty {
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try JSONEncoder().encode(body)

        let started = Date()

        if chatRequest.stream {
            let (bytes, response) = try await session.bytes(for: urlRequest)
            guard let http = response as? HTTPURLResponse else {
                throw AIClientError.invalidResponse
            }
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
            Logger.info("AI complete(stream) status=\(http.statusCode) elapsedMs=\(elapsedMs)")
            try Self.checkHTTPStatus(http)

            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if contentType.contains("application/json") && !contentType.contains("event-stream") {
                var data = Data()
                for try await byte in bytes {
                    try Task.checkCancellation()
                    data.append(byte)
                }
                let (text, usage) = try Self.parseNonStreamingJSON(data)
                continuation.yield(.delta(text))
                continuation.yield(.completed(finishReason: "stop", usage: usage))
                continuation.finish()
                return
            }

            var decoder = SSEDecoder()
            var buffer = Data()
            var receivedText = false
            var sawDone = false
            var lastFinishReason: String?
            var capturedUsage: AIUsage?

            func handlePayload(_ payload: String) throws {
                let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed == "[DONE]" {
                    sawDone = true
                    return
                }
                guard let data = trimmed.data(using: .utf8) else { return }
                let chunk = try JSONDecoder().decode(ChatStreamChunk.self, from: data)
                if chunk.error != nil {
                    throw AIClientError.streamInterrupted(reason: "provider_error")
                }
                if let usage = chunk.usage?.toModel() {
                    capturedUsage = usage
                }
                if let choice = chunk.choices?.first {
                    if choice.error != nil {
                        throw AIClientError.streamInterrupted(reason: "choice_error")
                    }
                    if let content = choice.delta?.content, !content.isEmpty {
                        receivedText = true
                        continuation.yield(.delta(content))
                    }
                    if let reason = choice.finishReason, !reason.isEmpty {
                        lastFinishReason = reason
                    }
                }
            }

            for try await byte in bytes {
                try Task.checkCancellation()
                buffer.append(byte)
                if byte == 0x0A || buffer.count >= 1024 {
                    let events = decoder.feed(buffer)
                    buffer.removeAll(keepingCapacity: true)
                    for event in events {
                        try handlePayload(event)
                    }
                    if sawDone { break }
                }
            }
            if !buffer.isEmpty {
                for event in decoder.feed(buffer) {
                    try handlePayload(event)
                }
            }
            for event in decoder.finish() {
                try handlePayload(event)
            }

            guard receivedText else {
                throw AIClientError.emptyResponse
            }
            if let reason = lastFinishReason, reason != "stop" {
                throw AIClientError.streamInterrupted(reason: reason)
            }
            guard sawDone || lastFinishReason == "stop" else {
                throw AIClientError.streamInterrupted(reason: "unexpected_eof")
            }

            continuation.yield(.completed(finishReason: lastFinishReason ?? "stop", usage: capturedUsage))
            continuation.finish()
        } else {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else {
                throw AIClientError.invalidResponse
            }
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
            Logger.info("AI complete status=\(http.statusCode) elapsedMs=\(elapsedMs)")
            try Self.checkHTTPStatus(http)

            let (text, usage) = try Self.parseNonStreamingJSON(data)
            continuation.yield(.delta(text))
            continuation.yield(.completed(finishReason: "stop", usage: usage))
            continuation.finish()
        }
    }

    private struct ResolvedConnection {
        let baseURL: String
        let apiKey: String?
    }

    private func resolveConnection(providerID: UUID) throws -> ResolvedConnection {
        guard let provider = ProviderRegistry.resolveProvider(id: providerID, in: providersProvider()) else {
            throw AIClientError.providerNotFound
        }
        guard provider.enabled else {
            throw AIClientError.providerDisabled
        }
        guard provider.isSupportedProtocol else {
            throw AIClientError.unsupportedProtocol(provider.rawAPIType ?? "")
        }
        guard case .success(let normalizedURL) = ProviderRegistry.normalizeBaseURL(provider.baseURL) else {
            throw AIClientError.invalidBaseURL(provider.baseURL)
        }

        if provider.auth == .none {
            return ResolvedConnection(baseURL: normalizedURL, apiKey: nil)
        }

        let key: String?
        if let override = apiKeyOverride {
            key = try override(provider.id, normalizedURL)
        } else {
            key = try ProviderCredentialStore.readKey(providerID: provider.id, normalizedBaseURL: normalizedURL)
        }
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let finalKey = trimmed, !finalKey.isEmpty else {
            throw AIClientError.missingAPIKey
        }
        return ResolvedConnection(baseURL: normalizedURL, apiKey: finalKey)
    }

    private static func checkHTTPStatus(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200...299:
            return
        case 401:
            throw AIClientError.unauthorized
        case 402:
            throw AIClientError.paymentRequired
        case 403:
            throw AIClientError.forbidden
        case 404:
            throw AIClientError.notFound(statusCode: 404)
        case 429:
            let retryHeader = response.value(forHTTPHeaderField: "Retry-After")
            let retrySeconds = retryHeader.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            throw AIClientError.rateLimited(retryAfterSeconds: retrySeconds)
        case 400, 422:
            throw AIClientError.badRequest(statusCode: response.statusCode)
        case 500...599:
            throw AIClientError.serverError(statusCode: response.statusCode)
        default:
            throw AIClientError.badRequest(statusCode: response.statusCode)
        }
    }

    private static func mapURLError(_ error: URLError) -> AIClientError {
        switch error.code {
        case .cancelled:
            return .cancelled
        case .timedOut:
            return .timeout
        default:
            return .networkFailure(code: error.errorCode)
        }
    }

    private static func parseNonStreamingJSON(_ data: Data) throws -> (String, AIUsage?) {
        let decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        if decoded.error != nil {
            throw AIClientError.invalidResponse
        }
        guard let choice = decoded.choices?.first else {
            throw AIClientError.emptyResponse
        }
        if let reason = choice.finishReason, reason != "stop" {
            throw AIClientError.streamInterrupted(reason: reason)
        }
        let content = choice.message?.content ?? ""
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIClientError.emptyResponse
        }
        return (content, decoded.usage?.toModel())
    }
}

// MARK: - Wire DTOs

private struct ChatCompletionBody: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }

    struct StreamOptions: Encodable {
        let includeUsage: Bool

        private enum CodingKeys: String, CodingKey {
            case includeUsage = "include_usage"
        }
    }

    let model: String
    let stream: Bool
    let messages: [Message]
    let streamOptions: StreamOptions?

    private enum CodingKeys: String, CodingKey {
        case model
        case stream
        case messages
        case streamOptions = "stream_options"
    }
}

private struct UsageDTO: Decodable {
    let promptTokens: Int?
    let completionTokens: Int?
    let totalTokens: Int?
    let cost: Double?

    private enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
        case cost
    }

    func toModel() -> AIUsage? {
        guard promptTokens != nil || completionTokens != nil || totalTokens != nil || cost != nil else {
            return nil
        }
        return AIUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            totalTokens: totalTokens,
            costUSD: cost
        )
    }
}

private struct ModelsResponse: Decodable {
    struct ModelItem: Decodable {
        struct Architecture: Decodable {
            let inputModalities: [String]?
            let outputModalities: [String]?

            private enum CodingKeys: String, CodingKey {
                case inputModalities = "input_modalities"
                case outputModalities = "output_modalities"
            }
        }

        let id: String
        let name: String?
        let architecture: Architecture?

        var supportsTextIO: Bool {
            guard let arch = architecture else { return true }
            let inputOK = arch.inputModalities.map { $0.contains("text") } ?? true
            let outputOK = arch.outputModalities.map { $0.contains("text") } ?? true
            return inputOK && outputOK
        }
    }

    let data: [ModelItem]
}

private struct ErrorEnvelope: Decodable {
    let message: String?
    let code: Int?

    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            self.message = try? container.decodeIfPresent(String.self, forKey: .message)
            self.code = try? container.decodeIfPresent(Int.self, forKey: .code)
        } else {
            self.message = try? decoder.singleValueContainer().decode(String.self)
            self.code = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case message
        case code
    }
}

private struct ChatCompletionResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }

        let message: Message?
        let finishReason: String?

        private enum CodingKeys: String, CodingKey {
            case message
            case finishReason = "finish_reason"
        }
    }

    let choices: [Choice]?
    let error: ErrorEnvelope?
    let usage: UsageDTO?
}

private struct ChatStreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            let content: String?
        }

        let delta: Delta?
        let finishReason: String?
        let error: ErrorEnvelope?

        private enum CodingKeys: String, CodingKey {
            case delta
            case finishReason = "finish_reason"
            case error
        }
    }

    let choices: [Choice]?
    let error: ErrorEnvelope?
    let usage: UsageDTO?
}
