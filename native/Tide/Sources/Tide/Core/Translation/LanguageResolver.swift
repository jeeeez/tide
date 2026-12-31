import Foundation
import NaturalLanguage

enum LanguageResolver {
    static func detectLanguage(for text: String) -> TranslationLanguage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 2)

        if let top = hypotheses.max(by: { $0.value < $1.value }), top.value >= 0.55 {
            if let mapped = mapNLLanguage(top.key) {
                return mapped
            }
        }

        // Fallback heuristic for very short text (1-2 Chinese or ASCII English words)
        var hanCount = 0
        var latinCount = 0
        for scalar in trimmed.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value) {
                hanCount += 1
            } else if (0x0041...0x005A).contains(scalar.value) || (0x0061...0x007A).contains(scalar.value) {
                latinCount += 1
            }
        }
        if hanCount > 0 && hanCount >= latinCount {
            return .zhHans
        }
        if latinCount > 0 && hanCount == 0 && trimmed.count <= 32 {
            return .en
        }
        return nil
    }

    static func resolveAutoTarget(
        detectedSource: TranslationLanguage?,
        primary: TranslationLanguage,
        secondary: TranslationLanguage
    ) -> TranslationLanguage {
        guard let detected = detectedSource else {
            return primary
        }
        // Only merge zh-Hans and zh-Hant in automatic target selection.
        let sameLanguage: Bool = {
            if detected.isChinese && primary.isChinese { return true }
            return detected == primary
        }()
        return sameLanguage ? secondary : primary
    }

    private static func mapNLLanguage(_ lang: NLLanguage) -> TranslationLanguage? {
        switch lang {
        case .simplifiedChinese: return .zhHans
        case .traditionalChinese: return .zhHant
        case .english: return .en
        case .japanese: return .ja
        case .korean: return .ko
        case .french: return .fr
        case .german: return .de
        case .spanish: return .es
        case .italian: return .it
        case .portuguese: return .pt
        case .russian: return .ru
        default: return nil
        }
    }
}
