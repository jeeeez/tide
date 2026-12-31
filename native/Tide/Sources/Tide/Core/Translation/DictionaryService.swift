import Foundation

final class DictionaryService: @unchecked Sendable {
    private let client: AIClient

    init(client: AIClient) {
        self.client = client
    }

    /// Returns true if the input is a single English word candidate (1-64 chars, letters with optional internal hyphen/apostrophe).
    static func isEnglishWordCandidate(_ text: String, explicitSource: String) -> Bool {
        if explicitSource != TranslationLanguage.autoCode && explicitSource != TranslationLanguage.en.rawValue {
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return false }
        let pattern = "^[A-Za-z]+(?:['’\\-][A-Za-z]+)*$"
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }

    func lookup(word: String, targetLanguage: String, model: ModelRef) async throws -> DictionaryEntry {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetName = TranslationLanguage.promptDisplayName(for: targetLanguage)
        let systemPrompt = """
        You are a concise English dictionary. Explain the requested English word in \(targetName).
        Return ONLY valid JSON with this exact schema:
        {"word":"<word>","ipa":"<optional IPA or null>","senses":[{"partOfSpeech":"<noun/verb/adj/etc>","definition":"<concise definition in \(targetName)>","example":"<short English example>","translatedExample":"<translation in \(targetName)>"}]}
        Include at most 3 common senses and 1 bilingual example per sense. Omit uncertain IPA (use null). No markdown commentary.
        """
        let request = ChatRequest(
            providerID: model.providerID,
            modelID: model.modelID,
            messages: [
                .system(systemPrompt),
                .user(trimmed),
            ],
            stream: false
        )

        var output = ""
        for try await event in client.complete(request) {
            if case .delta(let chunk) = event {
                output += chunk
            }
        }
        return try Self.parseEntry(from: output, expectedWord: trimmed)
    }

    private static func parseEntry(from raw: String, expectedWord: String) throws -> DictionaryEntry {
        let stripped = stripOuterCodeFence(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let data = stripped.data(using: .utf8) else {
            throw AIClientError.invalidResponse
        }
        let decoded = try JSONDecoder().decode(DictionaryEntry.self, from: data)
        let word = decoded.word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, word.count <= 80 else {
            throw AIClientError.invalidResponse
        }
        let validSenses = decoded.senses.prefix(3).filter { sense in
            !sense.partOfSpeech.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !sense.definition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.map { sense in
            DictionarySense(
                partOfSpeech: String(sense.partOfSpeech.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32)),
                definition: String(sense.definition.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240)),
                example: String(sense.example.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240)),
                translatedExample: String(sense.translatedExample.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
            )
        }
        guard !validSenses.isEmpty else {
            throw AIClientError.invalidResponse
        }
        let cleanedIPA = decoded.ipa?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ipa = (cleanedIPA?.isEmpty == false) ? String(cleanedIPA!.prefix(64)) : nil
        return DictionaryEntry(word: word.isEmpty ? expectedWord : word, ipa: ipa, senses: validSenses)
    }

    private static func stripOuterCodeFence(_ input: String) -> String {
        guard input.hasPrefix("```") else { return input }
        var lines = input.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2 else { return input }
        lines.removeFirst()
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces) == "```" {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
