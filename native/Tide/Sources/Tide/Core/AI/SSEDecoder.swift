import Foundation

/// Incremental UTF-8 Server-Sent Events (SSE) decoder.
/// Handles split network chunks, multi-line `data:` fields, and comment lines
/// such as OpenRouter's `: OPENROUTER PROCESSING` keep-alives.
struct SSEDecoder: Sendable {
    private var lineBuffer = Data()
    private var pendingDataLines: [String] = []

    mutating func feed(_ bytes: Data) -> [String] {
        var events: [String] = []
        for byte in bytes {
            if byte == 0x0A { // '\n'
                if let last = lineBuffer.last, last == 0x0D { // strip '\r'
                    lineBuffer.removeLast()
                }
                let line = String(decoding: lineBuffer, as: UTF8.self)
                lineBuffer.removeAll(keepingCapacity: true)
                if let event = processLine(line) {
                    events.append(event)
                }
            } else {
                lineBuffer.append(byte)
            }
        }
        return events
    }

    mutating func finish() -> [String] {
        var events: [String] = []
        if !lineBuffer.isEmpty {
            if let last = lineBuffer.last, last == 0x0D {
                lineBuffer.removeLast()
            }
            let line = String(decoding: lineBuffer, as: UTF8.self)
            lineBuffer.removeAll(keepingCapacity: false)
            if let event = processLine(line) {
                events.append(event)
            }
        }
        if !pendingDataLines.isEmpty {
            let payload = pendingDataLines.joined(separator: "\n")
            pendingDataLines.removeAll()
            events.append(payload)
        }
        return events
    }

    private mutating func processLine(_ line: String) -> String? {
        if line.isEmpty {
            guard !pendingDataLines.isEmpty else { return nil }
            let payload = pendingDataLines.joined(separator: "\n")
            pendingDataLines.removeAll(keepingCapacity: true)
            return payload
        }
        // Ignore comments (e.g. ": OPENROUTER PROCESSING")
        if line.hasPrefix(":") {
            return nil
        }
        if line.hasPrefix("data:") {
            var value = line.dropFirst(5)
            if value.first == " " {
                value = value.dropFirst()
            }
            pendingDataLines.append(String(value))
        }
        return nil
    }
}
