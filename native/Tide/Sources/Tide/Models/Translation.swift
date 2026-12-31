import Foundation

// MARK: - Languages

enum TranslationLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case fr = "fr"
    case de = "de"
    case es = "es"
    case it = "it"
    case pt = "pt"
    case ru = "ru"

    static let autoCode = "auto"

    var id: String { rawValue }

    var localizedName: String {
        L10n.t("lang.\(rawValue)")
    }

    var promptName: String {
        switch self {
        case .zhHans: return "Simplified Chinese"
        case .zhHant: return "Traditional Chinese"
        case .en: return "English"
        case .ja: return "Japanese"
        case .ko: return "Korean"
        case .fr: return "French"
        case .de: return "German"
        case .es: return "Spanish"
        case .it: return "Italian"
        case .pt: return "Portuguese"
        case .ru: return "Russian"
        }
    }

    static func localizedDisplayName(for code: String) -> String {
        if code == autoCode { return L10n.t("translation.autoDetect") }
        return TranslationLanguage(rawValue: code)?.localizedName ?? code
    }

    static func promptDisplayName(for code: String) -> String {
        TranslationLanguage(rawValue: code)?.promptName ?? code
    }

    var isChinese: Bool {
        self == .zhHans || self == .zhHant
    }
}

// MARK: - Configuration

struct TranslationConfig: Codable, Equatable, Sendable {
    static let defaultSelectionShortcut = "Option+Shift+T"
    static let defaultPrimaryTarget = TranslationLanguage.zhHans.rawValue
    static let defaultSecondaryTarget = TranslationLanguage.en.rawValue
    static let defaultDebounceMs = 500
    static let defaultHistoryLimit = 200
    static let maxInputCharacters = 12_000

    var selectionShortcut: String?
    var defaultModel: ModelRef?
    var rememberLastModel: Bool?
    var primaryTarget: String?
    var secondaryTarget: String?
    var autoTranslate: Bool?
    var debounceMs: Int?
    var stream: Bool?
    var styleInstruction: String?
    var dictionaryEnabled: Bool?
    var historyEnabled: Bool?
    var historyLimit: Int?

    init(
        selectionShortcut: String? = nil,
        defaultModel: ModelRef? = nil,
        rememberLastModel: Bool? = true,
        primaryTarget: String? = TranslationConfig.defaultPrimaryTarget,
        secondaryTarget: String? = TranslationConfig.defaultSecondaryTarget,
        autoTranslate: Bool? = true,
        debounceMs: Int? = TranslationConfig.defaultDebounceMs,
        stream: Bool? = true,
        styleInstruction: String? = "",
        dictionaryEnabled: Bool? = true,
        historyEnabled: Bool? = false,
        historyLimit: Int? = TranslationConfig.defaultHistoryLimit
    ) {
        self.selectionShortcut = selectionShortcut
        self.defaultModel = defaultModel
        self.rememberLastModel = rememberLastModel
        self.primaryTarget = primaryTarget
        self.secondaryTarget = secondaryTarget
        self.autoTranslate = autoTranslate
        self.debounceMs = debounceMs
        self.stream = stream
        self.styleInstruction = styleInstruction
        self.dictionaryEnabled = dictionaryEnabled
        self.historyEnabled = historyEnabled
        self.historyLimit = historyLimit
    }

    private enum CodingKeys: String, CodingKey {
        case selectionShortcut
        case defaultModel
        case rememberLastModel
        case primaryTarget
        case secondaryTarget
        case autoTranslate
        case debounceMs
        case stream
        case styleInstruction
        case dictionaryEnabled
        case historyEnabled
        case historyLimit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.selectionShortcut = try container.decodeIfPresent(String.self, forKey: .selectionShortcut)
        self.defaultModel = try? container.decodeIfPresent(ModelRef.self, forKey: .defaultModel)
        self.rememberLastModel = try container.decodeIfPresent(Bool.self, forKey: .rememberLastModel)
        self.primaryTarget = try container.decodeIfPresent(String.self, forKey: .primaryTarget)
        self.secondaryTarget = try container.decodeIfPresent(String.self, forKey: .secondaryTarget)
        self.autoTranslate = try container.decodeIfPresent(Bool.self, forKey: .autoTranslate)
        self.debounceMs = try container.decodeIfPresent(Int.self, forKey: .debounceMs)
        self.stream = try container.decodeIfPresent(Bool.self, forKey: .stream)
        self.styleInstruction = try container.decodeIfPresent(String.self, forKey: .styleInstruction)
        self.dictionaryEnabled = try container.decodeIfPresent(Bool.self, forKey: .dictionaryEnabled)
        self.historyEnabled = try container.decodeIfPresent(Bool.self, forKey: .historyEnabled)
        self.historyLimit = try container.decodeIfPresent(Int.self, forKey: .historyLimit)
    }

    /// Empty string means user explicitly cleared the shortcut; nil means use default.
    var effectiveSelectionShortcut: String {
        guard let selectionShortcut else { return Self.defaultSelectionShortcut }
        return selectionShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var effectiveRememberLastModel: Bool { rememberLastModel ?? true }
    var effectivePrimaryTarget: TranslationLanguage {
        TranslationLanguage(rawValue: primaryTarget ?? "") ?? .zhHans
    }
    var effectiveSecondaryTarget: TranslationLanguage {
        TranslationLanguage(rawValue: secondaryTarget ?? "") ?? .en
    }
    var effectiveAutoTranslate: Bool { autoTranslate ?? true }
    var effectiveDebounceMs: Int {
        min(2000, max(200, debounceMs ?? Self.defaultDebounceMs))
    }
    var effectiveStream: Bool { stream ?? true }
    var effectiveStyleInstruction: String {
        (styleInstruction ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var effectiveDictionaryEnabled: Bool { dictionaryEnabled ?? true }
    var effectiveHistoryEnabled: Bool { historyEnabled ?? false }
    var effectiveHistoryLimit: Int {
        min(1000, max(10, historyLimit ?? Self.defaultHistoryLimit))
    }
}

// MARK: - Translation Protocol

struct TranslationRequest: Sendable {
    let id: UUID
    let text: String
    let source: String // BCP 47 or "auto"
    let target: String // Resolved BCP 47
    let model: ModelRef
    let stream: Bool
    let styleInstruction: String
}

enum TranslationEvent: Sendable {
    case delta(String)
    case completed(usage: AIUsage? = nil)
}

protocol Translating: Sendable {
    func translate(_ request: TranslationRequest) -> AsyncThrowingStream<TranslationEvent, Error>
}

// MARK: - Dictionary

struct DictionarySense: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let partOfSpeech: String
    let definition: String
    let example: String
    let translatedExample: String

    init(
        id: UUID = UUID(),
        partOfSpeech: String,
        definition: String,
        example: String,
        translatedExample: String
    ) {
        self.id = id
        self.partOfSpeech = partOfSpeech
        self.definition = definition
        self.example = example
        self.translatedExample = translatedExample
    }

    private enum CodingKeys: String, CodingKey {
        case partOfSpeech
        case definition
        case example
        case translatedExample
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = UUID()
        self.partOfSpeech = try container.decode(String.self, forKey: .partOfSpeech)
        self.definition = try container.decode(String.self, forKey: .definition)
        self.example = (try? container.decodeIfPresent(String.self, forKey: .example)) ?? ""
        self.translatedExample = (try? container.decodeIfPresent(String.self, forKey: .translatedExample)) ?? ""
    }
}

struct DictionaryEntry: Codable, Equatable, Sendable {
    let word: String
    let ipa: String?
    let senses: [DictionarySense]
}

// MARK: - History

struct TranslationHistoryItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var createdAt: Date
    let sourceText: String
    let translatedText: String
    let sourceLanguage: String
    let detectedLanguage: String?
    let targetLanguage: String
    let modelRef: ModelRef
    let providerName: String
    let modelName: String
    var dictionary: DictionaryEntry?
    var usage: AIUsage?
}

struct TranslationHistoryFile: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var items: [TranslationHistoryItem]

    init(schemaVersion: Int = Self.currentSchemaVersion, items: [TranslationHistoryItem] = []) {
        self.schemaVersion = schemaVersion
        self.items = items
    }
}
