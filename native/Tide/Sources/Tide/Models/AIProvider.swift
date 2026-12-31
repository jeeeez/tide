import Foundation

// MARK: - Provider & Model Configuration

enum AIProviderPreset: String, CaseIterable, Codable, Identifiable {
    case openrouter
    case openai
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openrouter: return "OpenRouter"
        case .openai: return "OpenAI"
        case .custom: return L10n.t("ai.preset.custom")
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .openai: return "https://api.openai.com/v1"
        case .custom: return ""
        }
    }

    var defaultAuthMode: AIAuthMode {
        switch self {
        case .openrouter, .openai: return .bearer
        case .custom: return .bearer
        }
    }

    var requiresAPIKey: Bool {
        self == .openrouter
    }
}

enum AIAPIType: String, CaseIterable, Codable, Identifiable {
    case openaiCompatible = "openai-compatible"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openaiCompatible: return "OpenAI Compatible"
        }
    }
}

enum AIAuthMode: String, CaseIterable, Codable, Identifiable {
    case bearer
    case none

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bearer: return "Bearer API Key"
        case .none: return L10n.t("ai.auth.none")
        }
    }
}

struct AIModelConfig: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var displayName: String?
    var enabled: Bool

    init(id: String, displayName: String? = nil, enabled: Bool = true) {
        self.id = id
        self.displayName = displayName
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case enabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    var resolvedDisplayName: String {
        let trimmed = (displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }
}

struct AIProviderConfig: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var preset: AIProviderPreset
    var apiType: AIAPIType
    var baseURL: String
    var auth: AIAuthMode
    var enabled: Bool
    var models: [AIModelConfig]

    /// Preserves unknown apiType strings from newer config files without breaking the app.
    var rawAPIType: String?

    init(
        id: UUID = UUID(),
        name: String,
        preset: AIProviderPreset = .openrouter,
        apiType: AIAPIType = .openaiCompatible,
        baseURL: String,
        auth: AIAuthMode = .bearer,
        enabled: Bool = true,
        models: [AIModelConfig] = [],
        rawAPIType: String? = nil
    ) {
        self.id = id
        self.name = name
        self.preset = preset
        self.apiType = apiType
        self.baseURL = baseURL
        self.auth = auth
        self.enabled = enabled
        self.models = models
        self.rawAPIType = rawAPIType
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case preset
        case apiType
        case baseURL
        case auth
        case enabled
        case models
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        self.name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        if let rawPreset = try? container.decodeIfPresent(String.self, forKey: .preset),
           let parsed = AIProviderPreset(rawValue: rawPreset)
        {
            self.preset = parsed
        } else {
            self.preset = .custom
        }

        let decodedType = try? container.decodeIfPresent(String.self, forKey: .apiType)
        if let decodedType, let parsed = AIAPIType(rawValue: decodedType) {
            self.apiType = parsed
            self.rawAPIType = nil
        } else {
            self.apiType = .openaiCompatible
            self.rawAPIType = decodedType
        }

        self.baseURL = (try? container.decodeIfPresent(String.self, forKey: .baseURL)) ?? ""
        if let rawAuth = try? container.decodeIfPresent(String.self, forKey: .auth),
           let parsed = AIAuthMode(rawValue: rawAuth)
        {
            self.auth = parsed
        } else {
            self.auth = .bearer
        }
        self.enabled = (try? container.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        self.models = (try? container.decodeIfPresent([AIModelConfig].self, forKey: .models)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(preset, forKey: .preset)
        try container.encode(rawAPIType ?? apiType.rawValue, forKey: .apiType)
        try container.encode(baseURL, forKey: .baseURL)
        try container.encode(auth, forKey: .auth)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(models, forKey: .models)
    }

    var isSupportedProtocol: Bool {
        rawAPIType == nil || AIAPIType(rawValue: rawAPIType!) != nil
    }
}

struct ModelRef: Codable, Hashable, Sendable {
    let providerID: UUID
    let modelID: String
}

struct ResolvedModelOption: Identifiable, Hashable, Sendable {
    let ref: ModelRef
    let providerName: String
    let providerHost: String
    let modelDisplayName: String
    let needsDisambiguation: Bool

    var id: ModelRef { ref }

    var label: String {
        if needsDisambiguation {
            return "\(providerName) / \(modelDisplayName) (\(ref.modelID))"
        }
        return "\(providerName) / \(modelDisplayName)"
    }
}

struct ModelDescriptor: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String?
    let supportsText: Bool

    init(id: String, displayName: String? = nil, supportsText: Bool = true) {
        self.id = id
        self.displayName = displayName
        self.supportsText = supportsText
    }
}

// MARK: - Chat Protocol

struct ChatMessage: Sendable {
    let role: String
    let content: String

    static func system(_ content: String) -> ChatMessage {
        ChatMessage(role: "system", content: content)
    }

    static func user(_ content: String) -> ChatMessage {
        ChatMessage(role: "user", content: content)
    }
}

struct ChatRequest: Sendable {
    let providerID: UUID
    let modelID: String
    let messages: [ChatMessage]
    let stream: Bool
}

struct AIUsage: Codable, Equatable, Sendable {
    let promptTokens: Int?
    let completionTokens: Int?
    let totalTokens: Int?
    let costUSD: Double?

    var effectiveTotalTokens: Int? {
        if let totalTokens { return totalTokens }
        if let p = promptTokens, let c = completionTokens { return p + c }
        return nil
    }

    var formattedSummary: String {
        var parts: [String] = []
        if let total = effectiveTotalTokens, total > 0 {
            parts.append("\(total) tok")
        }
        if let cost = costUSD, cost >= 0 {
            if cost == 0 {
                parts.append("$0")
            } else if cost < 0.0001 {
                parts.append(String(format: "$%.6f", cost))
            } else if cost < 0.01 {
                parts.append(String(format: "$%.5f", cost))
            } else {
                parts.append(String(format: "$%.4f", cost))
            }
        }
        return parts.joined(separator: " · ")
    }

    var formattedDetail: String {
        var lines: [String] = []
        if let p = promptTokens { lines.append("Input: \(p) tokens") }
        if let c = completionTokens { lines.append("Output: \(c) tokens") }
        if let t = effectiveTotalTokens { lines.append("Total: \(t) tokens") }
        if let cost = costUSD { lines.append(String(format: "Cost: $%.6f", cost)) }
        return lines.joined(separator: "\n")
    }
}

enum ChatEvent: Sendable {
    case delta(String)
    case completed(finishReason: String?, usage: AIUsage? = nil)
}

enum AIClientError: Error, LocalizedError, Equatable, Sendable {
    case providerNotFound
    case providerDisabled
    case unsupportedProtocol(String)
    case invalidBaseURL(String)
    case missingAPIKey
    case keychainError(Int32)
    case unauthorized
    case forbidden
    case paymentRequired
    case notFound(statusCode: Int)
    case badRequest(statusCode: Int)
    case rateLimited(retryAfterSeconds: Int?)
    case serverError(statusCode: Int)
    case streamUnsupported
    case streamInterrupted(reason: String?)
    case networkFailure(code: Int)
    case timeout
    case emptyResponse
    case invalidResponse
    case cancelled

    var errorDescription: String? {
        switch self {
        case .providerNotFound:
            return L10n.t("ai.error.providerNotFound")
        case .providerDisabled:
            return L10n.t("ai.error.providerDisabled")
        case .unsupportedProtocol:
            return L10n.t("ai.error.unsupportedProtocol")
        case .invalidBaseURL:
            return L10n.t("ai.error.invalidBaseURL")
        case .missingAPIKey:
            return L10n.t("ai.error.missingAPIKey")
        case .keychainError:
            return L10n.t("ai.error.keychain")
        case .unauthorized:
            return L10n.t("ai.error.unauthorized")
        case .forbidden:
            return L10n.t("ai.error.forbidden")
        case .paymentRequired:
            return L10n.t("ai.error.paymentRequired")
        case .notFound(let code):
            return L10n.f("ai.error.notFound", code)
        case .badRequest(let code):
            return L10n.f("ai.error.badRequest", code)
        case .rateLimited(let retry):
            if let retry, retry > 0 {
                return L10n.f("ai.error.rateLimitedRetry", retry)
            }
            return L10n.t("ai.error.rateLimited")
        case .serverError(let code):
            return L10n.f("ai.error.serverError", code)
        case .streamUnsupported:
            return L10n.t("ai.error.streamUnsupported")
        case .streamInterrupted:
            return L10n.t("ai.error.streamInterrupted")
        case .networkFailure:
            return L10n.t("ai.error.network")
        case .timeout:
            return L10n.t("ai.error.timeout")
        case .emptyResponse:
            return L10n.t("ai.error.emptyResponse")
        case .invalidResponse:
            return L10n.t("ai.error.invalidResponse")
        case .cancelled:
            return nil
        }
    }
}

protocol AIClient: Sendable {
    func listModels(for providerID: UUID) async throws -> [ModelDescriptor]
    func complete(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error>
}
