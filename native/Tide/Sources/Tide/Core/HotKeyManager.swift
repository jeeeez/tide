import Carbon
import Foundation

enum HotKeyID: UInt32, CaseIterable {
    case quickCommand = 1
    case translateSelection = 2
}

final class HotKeyManager {
    private var hotKeyRefs: [HotKeyID: EventHotKeyRef] = [:]
    private var callbacks: [HotKeyID: () -> Void] = [:]
    private var eventHandlerRef: EventHandlerRef?

    private static var activeInstance: HotKeyManager?

    init() {
        HotKeyManager.activeInstance = self
        installHandler()
    }

    deinit {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr,
                      hotKeyID.signature == OSType(0x54494445),
                      let id = HotKeyID(rawValue: hotKeyID.id)
                else { return noErr }
                DispatchQueue.main.async {
                    HotKeyManager.activeInstance?.callbacks[id]?()
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
        if status != noErr {
            Logger.error("InstallEventHandler failed: \(status)")
        }
    }

    @discardableResult
    func register(id: HotKeyID = .quickCommand, accelerator: String, onPress: @escaping () -> Void) -> Bool {
        unregister(id: id)
        callbacks[id] = onPress
        guard let (keyCode, modifiers) = Self.parseAccelerator(accelerator) else {
            callbacks.removeValue(forKey: id)
            Logger.error("Unsupported shortcut accelerator (\(id)): \(accelerator)")
            return false
        }
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = OSType(0x54494445) // "TIDE"
        hotKeyID.id = id.rawValue
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[id] = ref
            Logger.info("Shortcut registered (\(id)): \(accelerator)")
            return true
        }
        callbacks.removeValue(forKey: id)
        Logger.error("RegisterEventHotKey failed (\(status)) for \(id) \(accelerator)")
        return false
    }

    func unregister(id: HotKeyID = .quickCommand) {
        if let ref = hotKeyRefs.removeValue(forKey: id) {
            UnregisterEventHotKey(ref)
        }
        callbacks.removeValue(forKey: id)
    }

    func unregisterAll() {
        for id in Array(hotKeyRefs.keys) {
            unregister(id: id)
        }
    }

    static func normalizedCombo(_ accelerator: String) -> (UInt32, UInt32)? {
        parseAccelerator(accelerator)
    }

    static func areConflicting(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = parseAccelerator(lhs), let b = parseAccelerator(rhs) else { return false }
        return a.0 == b.0 && a.1 == b.1
    }

    static func parseAccelerator(_ accelerator: String) -> (UInt32, UInt32)? {
        let parts = accelerator.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard parts.count >= 2, let keyToken = parts.last else { return nil }

        var modifiers: UInt32 = 0
        for part in parts.dropLast() {
            switch part {
            case "commandorcontrol", "cmdorctrl", "command", "cmd", "super":
                modifiers |= UInt32(cmdKey)
            case "control", "ctrl":
                modifiers |= UInt32(controlKey)
            case "alt", "option", "opt":
                modifiers |= UInt32(optionKey)
            case "shift":
                modifiers |= UInt32(shiftKey)
            default:
                return nil
            }
        }

        // Require at least one primary modifier (Cmd / Ctrl / Option)
        let primaryMask = UInt32(cmdKey | controlKey | optionKey)
        guard (modifiers & primaryMask) != 0 else { return nil }

        guard let keyCode = keyCodeMap[keyToken] else { return nil }
        return (keyCode, modifiers)
    }

    private static let keyCodeMap: [String: UInt32] = [
        "space": UInt32(kVK_Space),
        "return": UInt32(kVK_Return),
        "enter": UInt32(kVK_Return),
        "tab": UInt32(kVK_Tab),
        "escape": UInt32(kVK_Escape),
        "esc": UInt32(kVK_Escape),
        "a": UInt32(kVK_ANSI_A), "b": UInt32(kVK_ANSI_B), "c": UInt32(kVK_ANSI_C),
        "d": UInt32(kVK_ANSI_D), "e": UInt32(kVK_ANSI_E), "f": UInt32(kVK_ANSI_F),
        "g": UInt32(kVK_ANSI_G), "h": UInt32(kVK_ANSI_H), "i": UInt32(kVK_ANSI_I),
        "j": UInt32(kVK_ANSI_J), "k": UInt32(kVK_ANSI_K), "l": UInt32(kVK_ANSI_L),
        "m": UInt32(kVK_ANSI_M), "n": UInt32(kVK_ANSI_N), "o": UInt32(kVK_ANSI_O),
        "p": UInt32(kVK_ANSI_P), "q": UInt32(kVK_ANSI_Q), "r": UInt32(kVK_ANSI_R),
        "s": UInt32(kVK_ANSI_S), "t": UInt32(kVK_ANSI_T), "u": UInt32(kVK_ANSI_U),
        "v": UInt32(kVK_ANSI_V), "w": UInt32(kVK_ANSI_W), "x": UInt32(kVK_ANSI_X),
        "y": UInt32(kVK_ANSI_Y), "z": UInt32(kVK_ANSI_Z),
        "0": UInt32(kVK_ANSI_0), "1": UInt32(kVK_ANSI_1), "2": UInt32(kVK_ANSI_2),
        "3": UInt32(kVK_ANSI_3), "4": UInt32(kVK_ANSI_4), "5": UInt32(kVK_ANSI_5),
        "6": UInt32(kVK_ANSI_6), "7": UInt32(kVK_ANSI_7), "8": UInt32(kVK_ANSI_8),
        "9": UInt32(kVK_ANSI_9),
        "f1": UInt32(kVK_F1), "f2": UInt32(kVK_F2), "f3": UInt32(kVK_F3),
        "f4": UInt32(kVK_F4), "f5": UInt32(kVK_F5), "f6": UInt32(kVK_F6),
        "f7": UInt32(kVK_F7), "f8": UInt32(kVK_F8), "f9": UInt32(kVK_F9),
        "f10": UInt32(kVK_F10), "f11": UInt32(kVK_F11), "f12": UInt32(kVK_F12),
    ]
}
