import AppKit
import ApplicationServices
import Carbon
import Foundation

enum SelectionReadResult: Equatable, Sendable {
    case text(String)
    case selfApp
    case permissionDenied
    case empty
    case secureField
    case unavailable
    case timeout
    case stale
}

final class SelectionReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.jeffli.tide.selection-reader", qos: .userInitiated)
    private let lock = NSLock()
    private var latestTriggerID: UInt64 = 0

    func nextTriggerID() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        latestTriggerID &+= 1
        return latestTriggerID
    }

    private func isLatest(_ id: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return id == latestTriggerID
    }

    func readSelection(triggerID: UInt64, completion: @escaping @Sendable (SelectionReadResult) -> Void) {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let targetPID = frontApp?.processIdentifier else {
            completion(.unavailable)
            return
        }
        let targetBundle = frontApp?.bundleIdentifier ?? "unknown"
        if targetPID == ownPID {
            completion(.selfApp)
            return
        }
        guard AXIsProcessTrusted() else {
            Logger.warn("SelectionReader: AXIsProcessTrusted=false bundle=\(targetBundle)")
            completion(.permissionDenied)
            return
        }

        queue.async { [weak self] in
            guard let self, self.isLatest(triggerID) else {
                completion(.stale)
                return
            }

            let axResult = self.readViaAccessibility(targetPID: targetPID, bundleID: targetBundle, triggerID: triggerID)
            switch axResult {
            case .text, .secureField, .stale:
                completion(axResult)
                return
            case .empty, .unavailable, .timeout, .permissionDenied, .selfApp:
                break
            }

            guard self.isLatest(triggerID) else {
                completion(.stale)
                return
            }
            if let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier, currentPID != targetPID {
                completion(.stale)
                return
            }

            // Fallback: temporarily copy via Cmd+C and restore previous pasteboard contents.
            let fallbackResult = self.readViaCopyFallback(targetPID: targetPID, bundleID: targetBundle, triggerID: triggerID)
            if case .text = fallbackResult {
                completion(fallbackResult)
            } else if case .stale = fallbackResult {
                completion(.stale)
            } else {
                completion(axResult == .empty ? .empty : fallbackResult)
            }
        }
    }

    private func readViaAccessibility(targetPID: pid_t, bundleID: String, triggerID: UInt64) -> SelectionReadResult {
        let appElement = AXUIElementCreateApplication(targetPID)
        AXUIElementSetMessagingTimeout(appElement, 0.3)

        var focusedValue: CFTypeRef?
        let focusedErr = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        )

        guard isLatest(triggerID) else { return .stale }

        if focusedErr == .cannotComplete {
            Logger.info("SelectionReader AX focused timeout bundle=\(bundleID) err=\(focusedErr.rawValue)")
            return .timeout
        }
        guard focusedErr == .success, let focusedValue else {
            Logger.info("SelectionReader AX focused failed bundle=\(bundleID) err=\(focusedErr.rawValue)")
            return .unavailable
        }

        let focusedElement = focusedValue as! AXUIElement
        AXUIElementSetMessagingTimeout(focusedElement, 0.3)

        // Exclude secure password fields
        var roleValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(focusedElement, kAXSubroleAttribute as CFString, &roleValue) == .success,
           let subrole = roleValue as? String,
           subrole == kAXSecureTextFieldSubrole
        {
            Logger.info("SelectionReader AX secure field skipped bundle=\(bundleID)")
            return .secureField
        }

        var selectedValue: CFTypeRef?
        let selErr = AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedValue
        )

        guard isLatest(triggerID) else { return .stale }

        if selErr == .cannotComplete {
            Logger.info("SelectionReader AX selectedText timeout bundle=\(bundleID) err=\(selErr.rawValue)")
            return .timeout
        }
        guard selErr == .success, let text = selectedValue as? String else {
            Logger.info("SelectionReader AX selectedText failed bundle=\(bundleID) err=\(selErr.rawValue)")
            return .unavailable
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Logger.info("SelectionReader AX selectedText empty bundle=\(bundleID)")
            return .empty
        }
        Logger.info("SelectionReader AX success bundle=\(bundleID) len=\(text.count)")
        return .text(text)
    }

    private func readViaCopyFallback(targetPID: pid_t, bundleID: String, triggerID: UInt64) -> SelectionReadResult {
        let pb = NSPasteboard.general
        let initialChangeCount = pb.changeCount

        // Snapshot existing pasteboard items (types + raw Data) to restore afterwards.
        let snapshot: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        }

        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        else {
            return .unavailable
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)

        // Wait up to ~280ms for target app to update the pasteboard.
        var copiedText: String?
        let deadline = Date().addingTimeInterval(0.28)
        while Date() < deadline {
            if !isLatest(triggerID) {
                restorePasteboard(pb, snapshot: snapshot)
                return .stale
            }
            if pb.changeCount != initialChangeCount {
                copiedText = pb.string(forType: .string)
                break
            }
            Thread.sleep(forTimeInterval: 0.02)
        }

        // Always restore the user's previous pasteboard contents.
        if pb.changeCount != initialChangeCount {
            restorePasteboard(pb, snapshot: snapshot)
        }

        guard isLatest(triggerID) else { return .stale }
        if let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier, currentPID != targetPID {
            return .stale
        }

        guard let text = copiedText else {
            Logger.info("SelectionReader copy fallback no change bundle=\(bundleID)")
            return .unavailable
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Logger.info("SelectionReader copy fallback empty bundle=\(bundleID)")
            return .empty
        }
        Logger.info("SelectionReader copy fallback success bundle=\(bundleID) len=\(text.count)")
        return .text(text)
    }

    private func restorePasteboard(_ pb: NSPasteboard, snapshot: [[(NSPasteboard.PasteboardType, Data)]]) {
        pb.clearContents()
        guard !snapshot.isEmpty else { return }
        let items: [NSPasteboardItem] = snapshot.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs {
                item.setData(data, forType: type)
            }
            return item
        }
        pb.writeObjects(items)
    }

    static func promptAccessibilityPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
