import Foundation

actor TranslationHistoryStore {
    static let shared = TranslationHistoryStore()

    private var generation: UInt64 = 0
    private var isCorrupted = false
    private var cachedFile: TranslationHistoryFile?

    private static var directoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Tide/Translation", isDirectory: true)
    }

    private static var fileURL: URL {
        directoryURL.appendingPathComponent("history.json")
    }

    func currentGeneration() -> UInt64 {
        generation
    }

    func bumpGeneration() {
        generation &+= 1
    }

    func loadAll() -> (items: [TranslationHistoryItem], corrupted: Bool) {
        let fm = FileManager.default
        let url = Self.fileURL
        guard fm.fileExists(atPath: url.path) else {
            isCorrupted = false
            cachedFile = TranslationHistoryFile()
            return ([], false)
        }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(TranslationHistoryFile.self, from: data)
            isCorrupted = false
            cachedFile = decoded
            return (decoded.items, false)
        } catch {
            Logger.error("Translation history decode failed")
            isCorrupted = true
            return ([], true)
        }
    }

    @discardableResult
    func append(
        _ item: TranslationHistoryItem,
        expectedGeneration: UInt64,
        limit: Int
    ) throws -> Bool {
        guard expectedGeneration == generation else { return false }
        if cachedFile == nil {
            _ = loadAll()
        }
        guard !isCorrupted else { return false }

        var file = cachedFile ?? TranslationHistoryFile()
        if let first = file.items.first,
           first.sourceText == item.sourceText,
           first.translatedText == item.translatedText,
           first.sourceLanguage == item.sourceLanguage,
           first.targetLanguage == item.targetLanguage,
           first.modelRef == item.modelRef
        {
            file.items[0].createdAt = item.createdAt
            if let dict = item.dictionary {
                file.items[0].dictionary = dict
            }
        } else {
            file.items.insert(item, at: 0)
            let maxCount = max(10, limit)
            if file.items.count > maxCount {
                file.items = Array(file.items.prefix(maxCount))
            }
        }
        try persist(file)
        cachedFile = file
        return true
    }

    func attachDictionary(
        _ entry: DictionaryEntry,
        toItemID id: UUID,
        expectedGeneration: UInt64
    ) throws {
        guard expectedGeneration == generation else { return }
        guard !isCorrupted, var file = cachedFile else { return }
        guard let idx = file.items.firstIndex(where: { $0.id == id }) else { return }
        file.items[idx].dictionary = entry
        try persist(file)
        cachedFile = file
    }

    func delete(id: UUID) throws {
        generation &+= 1
        if cachedFile == nil {
            _ = loadAll()
        }
        guard !isCorrupted, var file = cachedFile else { return }
        file.items.removeAll { $0.id == id }
        try persist(file)
        cachedFile = file
    }

    func clearAll() throws {
        generation &+= 1
        isCorrupted = false
        let empty = TranslationHistoryFile()
        try persist(empty)
        cachedFile = empty
    }

    private func persist(_ file: TranslationHistoryFile) throws {
        let fm = FileManager.default
        let dir = Self.directoryURL
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
        } else {
            try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: dir.path)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)

        let url = Self.fileURL
        let tempURL = url.appendingPathExtension("tmp")
        try data.write(to: tempURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: tempURL.path)
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: url)
        }
        try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: url.path)
    }
}
