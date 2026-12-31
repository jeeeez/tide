import AppKit
import SwiftUI

struct SourceTextEditor: NSViewRepresentable {
    @Binding var text: String
    let theme: TideTheme
    let placeholder: String
    var onComposingChange: ((Bool) -> Void)?
    var onSubmitShortcut: (() -> Void)?
    var onUserTextChange: (() -> Void)?
    var focusToken: Int = 0

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = SubmittingTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.font = NSFont.systemFont(ofSize: 15)
        textView.textColor = NSColor(theme.appText)
        textView.insertionPointColor = theme.accentNSColor
        textView.string = text
        textView.placeholderText = placeholder
        textView.placeholderColor = NSColor(theme.appMuted.opacity(0.65))
        textView.onSubmitShortcut = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSubmitShortcut?()
        }
        textView.onClearUndoRequested = false

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastFocusToken = focusToken
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? SubmittingTextView else { return }

        textView.textColor = NSColor(theme.appText)
        textView.insertionPointColor = theme.accentNSColor
        textView.placeholderText = placeholder
        textView.placeholderColor = NSColor(theme.appMuted.opacity(0.65))

        if !textView.hasMarkedText() && textView.string != text {
            context.coordinator.isProgrammaticUpdate = true
            let selected = textView.selectedRanges
            textView.string = text
            if text.isEmpty {
                textView.undoManager?.removeAllActions()
            } else if let first = selected.first?.rangeValue, first.location <= text.utf16.count {
                let len = min(first.length, text.utf16.count - first.location)
                textView.setSelectedRange(NSRange(location: first.location, length: len))
            }
            textView.needsDisplay = true
            context.coordinator.isProgrammaticUpdate = false
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SourceTextEditor
        weak var textView: SubmittingTextView?
        var isProgrammaticUpdate = false
        var lastFocusToken = 0
        private var lastComposing = false

        init(_ parent: SourceTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate, let textView else { return }
            let composing = textView.hasMarkedText()
            if composing != lastComposing {
                lastComposing = composing
                parent.onComposingChange?(composing)
            }
            if !composing {
                parent.text = textView.string
                parent.onUserTextChange?()
            }
            textView.needsDisplay = true
        }
    }
}

final class SubmittingTextView: NSTextView {
    var placeholderText: String = ""
    var placeholderColor: NSColor = .secondaryLabelColor
    var onSubmitShortcut: (() -> Void)?
    var onClearUndoRequested = false

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Cmd+Return triggers immediate translation when not composing IME text.
        if !hasMarkedText(),
           event.keyCode == 36,
           mods.contains(.command)
        {
            onSubmitShortcut?()
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() && !placeholderText.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 15),
                .foregroundColor: placeholderColor,
            ]
            let inset = textContainerInset
            let linePadding = textContainer?.lineFragmentPadding ?? 5
            let point = NSPoint(x: inset.width + linePadding, y: inset.height)
            (placeholderText as NSString).draw(at: point, withAttributes: attrs)
        }
    }
}
