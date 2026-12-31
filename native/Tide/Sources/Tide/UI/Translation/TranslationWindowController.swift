import AppKit
import SwiftUI

@MainActor
final class TranslationWindowController: NSObject, NSWindowDelegate {
    private unowned let controller: AppController
    let viewModel: TranslationViewModel
    private var window: NSWindow?

    private static let frameDefaultsKey = "tide.translation.windowFrame"

    init(controller: AppController) {
        self.controller = controller
        self.viewModel = TranslationViewModel(controller: controller)
    }

    func applyTheme(_ theme: TideTheme) {
        window?.appearance = theme.nsAppearance
    }

    func refreshFromConfig() {
        viewModel.refreshFromConfig()
    }

    func show(theme: TideTheme, preferredScreen: NSScreen? = nil, incomingText: String? = nil, fromSelection: Bool = false) {
        viewModel.refreshFromConfig()

        if let window {
            window.appearance = theme.nsAppearance
            ensureOnScreen(window)
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            let rootView = TranslationView(viewModel: viewModel, controller: controller)
            let hosting = NSHostingView(rootView: rootView)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Tide · \(L10n.t("translation.windowTitle"))"
            win.minSize = NSSize(width: 720, height: 420)
            win.contentView = hosting
            win.delegate = self
            win.appearance = theme.nsAppearance
            win.isReleasedWhenClosed = false
            restoreOrCenter(win, on: preferredScreen)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.window = win
        }

        if let incomingText, !incomingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            viewModel.applyIncomingText(incomingText, fromSelection: fromSelection)
        } else {
            viewModel.focusInput()
        }
    }

    func windowDidMove(_ notification: Notification) {
        saveFrame()
    }

    func windowDidResize(_ notification: Notification) {
        saveFrame()
    }

    func windowWillClose(_ notification: Notification) {
        saveFrame()
        viewModel.handleWindowClose()
    }

    private func saveFrame() {
        guard let window else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: Self.frameDefaultsKey)
    }

    private func restoreOrCenter(_ window: NSWindow, on preferredScreen: NSScreen?) {
        if let raw = UserDefaults.standard.string(forKey: Self.frameDefaultsKey) {
            let saved = NSRectFromString(raw)
            if saved.width >= 720 && saved.height >= 420 {
                window.setFrame(saved, display: false)
                ensureOnScreen(window)
                return
            }
        }
        let screen = preferredScreen
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
        guard let screen else {
            window.center()
            return
        }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2
        )
        window.setFrameOrigin(origin)
    }

    private func ensureOnScreen(_ window: NSWindow) {
        let frame = window.frame
        let intersectsAny = NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
        guard !intersectsAny, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = NSSize(width: min(frame.width, visible.width), height: min(frame.height, visible.height))
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2
        )
        window.setFrame(NSRect(origin: origin, size: size), display: false)
    }
}
