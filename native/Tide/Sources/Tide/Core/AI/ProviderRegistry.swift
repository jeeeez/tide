import Foundation

enum ProviderRegistry {
    static func normalizeBaseURL(_ raw: String) -> Result<String, AIClientError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty
        else {
            return .failure(.invalidBaseURL(raw))
        }

        if components.user != nil || components.password != nil || components.query != nil || components.fragment != nil {
            return .failure(.invalidBaseURL(raw))
        }

        let isLoopback = host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
        if scheme == "https" {
            // allowed for remote and local
        } else if scheme == "http" && isLoopback {
            // allowed for local loopback only
        } else {
            return .failure(.invalidBaseURL(raw))
        }

        var normalized = components
        var path = normalized.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        if path == "/" {
            path = ""
        }
        normalized.path = path
        normalized.scheme = scheme
        normalized.host = host

        guard let urlString = normalized.string else {
            return .failure(.invalidBaseURL(raw))
        }
        return .success(urlString)
    }

    static func hostDisplay(for baseURL: String) -> String {
        guard let components = URLComponents(string: baseURL), let host = components.host else {
            return baseURL
        }
        if let port = components.port {
            return "\(host):\(port)"
        }
        return host
    }

    static func enabledModels(in providers: [AIProviderConfig]) -> [ResolvedModelOption] {
        var rawOptions: [(ref: ModelRef, providerName: String, host: String, displayName: String)] = []
        for provider in providers {
            guard provider.enabled,
                  provider.isSupportedProtocol,
                  case .success(let normalizedURL) = normalizeBaseURL(provider.baseURL)
            else { continue }

            let host = hostDisplay(for: normalizedURL)
            let pName = provider.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? host : provider.name
            var seenModelIDs = Set<String>()
            for model in provider.models where model.enabled {
                let id = model.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty, seenModelIDs.insert(id).inserted else { continue }
                rawOptions.append((
                    ref: ModelRef(providerID: provider.id, modelID: id),
                    providerName: pName,
                    host: host,
                    displayName: model.resolvedDisplayName
                ))
            }
        }

        var nameCounts: [String: Int] = [:]
        for item in rawOptions {
            let key = "\(item.providerName.lowercased())|\(item.displayName.lowercased())"
            nameCounts[key, default: 0] += 1
        }

        return rawOptions.map { item in
            let key = "\(item.providerName.lowercased())|\(item.displayName.lowercased())"
            return ResolvedModelOption(
                ref: item.ref,
                providerName: item.providerName,
                providerHost: item.host,
                modelDisplayName: item.displayName,
                needsDisambiguation: (nameCounts[key] ?? 0) > 1
            )
        }
    }

    /// Priority: valid last explicit selection (if enabled) -> valid default -> first available -> nil.
    static func resolveInitialModel(
        providers: [AIProviderConfig],
        translation: TranslationConfig
    ) -> ModelRef? {
        let available = enabledModels(in: providers)
        let availableSet = Set(available.map(\.ref))

        if translation.effectiveRememberLastModel,
           let last = LastModelStore.load(),
           availableSet.contains(last)
        {
            return last
        }

        if let defaultRef = translation.defaultModel,
           availableSet.contains(defaultRef)
        {
            return defaultRef
        }

        return available.first?.ref
    }

    static func resolveProvider(id: UUID, in providers: [AIProviderConfig]) -> AIProviderConfig? {
        providers.first(where: { $0.id == id })
    }

    static func validateProvider(_ provider: AIProviderConfig, pendingAPIKeyChange: CredentialDraftChange) -> String? {
        if provider.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.t("ai.validation.nameRequired")
        }
        guard provider.isSupportedProtocol else {
            return L10n.t("ai.error.unsupportedProtocol")
        }
        guard case .success(let normalizedURL) = normalizeBaseURL(provider.baseURL) else {
            return L10n.t("ai.error.invalidBaseURL")
        }

        var seen = Set<String>()
        for model in provider.models {
            let id = model.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.isEmpty {
                return L10n.t("ai.validation.modelIDEmpty")
            }
            if !seen.insert(id).inserted {
                return L10n.f("ai.validation.modelIDDuplicate", id)
            }
        }

        if provider.preset.requiresAPIKey || provider.auth == .bearer {
            let willHaveKey: Bool
            switch pendingAPIKeyChange {
            case .unchanged:
                willHaveKey = ProviderCredentialStore.hasKey(providerID: provider.id, normalizedBaseURL: normalizedURL)
            case .replace(let newKey):
                willHaveKey = !newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .remove:
                willHaveKey = false
            }
            if provider.preset.requiresAPIKey && !willHaveKey {
                return L10n.t("ai.validation.openRouterKeyRequired")
            }
        }
        return nil
    }
}
