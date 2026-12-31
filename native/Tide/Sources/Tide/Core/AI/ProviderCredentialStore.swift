import Foundation
import Security

enum CredentialDraftChange: Equatable, Sendable {
    case unchanged
    case replace(String)
    case remove
}

enum ProviderCredentialStore {
    private static var serviceName: String {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.jeffli.tide"
        return "\(bundleID).ai-provider"
    }

    static func accountKey(providerID: UUID, normalizedBaseURL: String) -> String {
        "\(providerID.uuidString.uppercased())@\(normalizedBaseURL)"
    }

    static func readKey(providerID: UUID, normalizedBaseURL: String) throws -> String? {
        let account = accountKey(providerID: providerID, normalizedBaseURL: normalizedBaseURL)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            Logger.error("Keychain read failed: status=\(status)")
            throw AIClientError.keychainError(status)
        }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            return nil
        }
        return key
    }

    static func hasKey(providerID: UUID, normalizedBaseURL: String) -> Bool {
        let account = accountKey(providerID: providerID, normalizedBaseURL: normalizedBaseURL)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return status == errSecSuccess
    }

    static func saveKey(_ key: String, providerID: UUID, normalizedBaseURL: String) throws {
        let account = accountKey(providerID: providerID, normalizedBaseURL: normalizedBaseURL)
        guard let data = key.data(using: .utf8) else {
            throw AIClientError.missingAPIKey
        }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            for (k, v) in attributes {
                addQuery[k] = v
            }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                Logger.error("Keychain add failed: status=\(addStatus)")
                throw AIClientError.keychainError(addStatus)
            }
            return
        }
        Logger.error("Keychain update failed: status=\(updateStatus)")
        throw AIClientError.keychainError(updateStatus)
    }

    static func deleteKey(providerID: UUID, normalizedBaseURL: String) throws {
        let account = accountKey(providerID: providerID, normalizedBaseURL: normalizedBaseURL)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        Logger.error("Keychain delete failed: status=\(status)")
        throw AIClientError.keychainError(status)
    }
}

// MARK: - UserDefaults Stores (Consent & Last Model)

enum ProviderAuthConsentStore {
    private static let key = "tide.ai.authorizedEndpoints.v1"

    private static func token(providerID: UUID, normalizedBaseURL: String) -> String {
        "\(providerID.uuidString.uppercased())|\(normalizedBaseURL)"
    }

    static func isAuthorized(providerID: UUID, normalizedBaseURL: String) -> Bool {
        let list = UserDefaults.standard.stringArray(forKey: key) ?? []
        return list.contains(token(providerID: providerID, normalizedBaseURL: normalizedBaseURL))
    }

    static func authorize(providerID: UUID, normalizedBaseURL: String) {
        var set = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        set.insert(token(providerID: providerID, normalizedBaseURL: normalizedBaseURL))
        UserDefaults.standard.set(Array(set), forKey: key)
    }

    static func revoke(providerID: UUID) {
        let prefix = "\(providerID.uuidString.uppercased())|"
        let filtered = (UserDefaults.standard.stringArray(forKey: key) ?? []).filter { !$0.hasPrefix(prefix) }
        UserDefaults.standard.set(filtered, forKey: key)
    }
}

enum LastModelStore {
    private static let providerKey = "tide.translation.lastProviderID"
    private static let modelKey = "tide.translation.lastModelID"
    private static let historyDecisionKey = "tide.translation.historyDecisionMade"

    static func load() -> ModelRef? {
        guard let pidRaw = UserDefaults.standard.string(forKey: providerKey),
              let pid = UUID(uuidString: pidRaw),
              let modelID = UserDefaults.standard.string(forKey: modelKey),
              !modelID.isEmpty
        else { return nil }
        return ModelRef(providerID: pid, modelID: modelID)
    }

    static func save(_ ref: ModelRef) {
        UserDefaults.standard.set(ref.providerID.uuidString, forKey: providerKey)
        UserDefaults.standard.set(ref.modelID, forKey: modelKey)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: providerKey)
        UserDefaults.standard.removeObject(forKey: modelKey)
    }

    static var hasDecidedHistory: Bool {
        get { UserDefaults.standard.bool(forKey: historyDecisionKey) }
        set { UserDefaults.standard.set(newValue, forKey: historyDecisionKey) }
    }
}
