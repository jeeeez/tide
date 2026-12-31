import AppKit
import SwiftUI

@MainActor
final class SelectionTranslationPopoverController: NSObject, NSWindowDelegate {
    private unowned let controller: AppController
    let viewModel: TranslationViewModel
    private var panel: SelectionFloatingPanel?
    private var isPinned = false
    private var currentWidth: CGFloat = 400
    private var currentMaxBodyHeight: CGFloat = 260
    private var lastAppliedHeight: CGFloat = 0

    init(controller: AppController) {
        self.controller = controller
        self.viewModel = TranslationViewModel(controller: controller)
    }

    func applyTheme(_ theme: TideTheme) {
        panel?.appearance = theme.nsAppearance
    }

    func refreshFromConfig() {
        viewModel.refreshFromConfig()
    }

    func show(theme: TideTheme, incomingText: String?, readFailure: SelectionReadResult? = nil) {
        viewModel.refreshFromConfig()

        let panel = ensurePanel()
        panel.appearance = theme.nsAppearance
        panel.isPinned = isPinned

        let dims = Self.preferredDimensions(for: incomingText)
        currentWidth = dims.width
        currentMaxBodyHeight = dims.maxBodyHeight
        lastAppliedHeight = 0

        let initialHeight = min(dims.maxBodyHeight, Self.estimatedInitialBodyHeight(for: incomingText, width: dims.width)) + Self.chromeHeight
        panel.setContentSize(NSSize(width: dims.width, height: initialHeight))
        lastAppliedHeight = initialHeight

        let anchor = NSEvent.mouseLocation
        position(panel, near: anchor)

        if let incomingText, !incomingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            viewModel.applyIncomingText(incomingText, fromSelection: true)
        } else if let readFailure {
            viewModel.handleSelectionReadFailure(readFailure)
        } else {
            viewModel.focusInput()
        }

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func updateContentHeight(_ measuredBodyHeight: CGFloat, bannerHeight: CGFloat) {
        guard let panel else { return }
        let clampedBody = min(currentMaxBodyHeight, max(72, ceil(measuredBodyHeight)))
        let targetHeight = clampedBody + Self.chromeHeight + ceil(bannerHeight)
        guard abs(targetHeight - lastAppliedHeight) >= 2 else { return }
        lastAppliedHeight = targetHeight

        // Keep top edge anchored so the popover expands/contracts downward smoothly.
        var frame = panel.frame
        let topY = frame.maxY
        frame.size.width = currentWidth
        frame.size.height = targetHeight
        frame.origin.y = topY - targetHeight

        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            if frame.minY < visible.minY + 8 {
                frame.origin.y = visible.minY + 8
            }
            if frame.maxY > visible.maxY - 8 {
                frame.origin.y = visible.maxY - frame.height - 8
            }
        }
        panel.setFrame(frame, display: true, animate: false)
    }

    func close() {
        guard let panel else { return }
        viewModel.stopCurrentWork()
        panel.orderOut(nil)
    }

    func togglePin() {
        isPinned.toggle()
        panel?.isPinned = isPinned
    }

    func expandToMainWindow() {
        let text = viewModel.sourceText
        close()
        controller.openTranslation(
            incomingText: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text,
            fromSelection: false
        )
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !isPinned else { return }
        if let panel, panel.attachedSheet != nil { return }
        if NSApp.windows.contains(where: { $0.parent == panel && $0.isVisible }) { return }
        close()
    }

    static let chromeHeight: CGFloat = 76 // header (36) + footer (38) + dividers (2)

    static func preferredDimensions(for text: String?) -> (width: CGFloat, maxBodyHeight: CGFloat) {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (width: 400, maxBodyHeight: 240)
        }
        let charCount = trimmed.count
        let lineCount = trimmed.components(separatedBy: .newlines).count

        let width: CGFloat
        if charCount >= 400 || lineCount >= 8 {
            width = 620
        } else if charCount >= 180 || lineCount >= 4 {
            width = 540
        } else if charCount >= 70 || lineCount >= 2 {
            width = 460
        } else {
            width = 400
        }

        let maxBodyHeight: CGFloat
        if charCount >= 600 || lineCount >= 12 {
            maxBodyHeight = 520
        } else if charCount >= 260 || lineCount >= 6 {
            maxBodyHeight = 440
        } else if charCount >= 100 || lineCount >= 3 {
            maxBodyHeight = 360
        } else {
            maxBodyHeight = 280
        }

        return (width: width, maxBodyHeight: maxBodyHeight)
    }

    private static func estimatedInitialBodyHeight(for text: String?, width: CGFloat) -> CGFloat {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 90 }
        let approxCharsPerLine = max(24, Int((width - 24) / 7.5))
        let wrappedLines = trimmed.components(separatedBy: .newlines).reduce(0) { sum, line in
            sum + max(1, (line.count + approxCharsPerLine - 1) / approxCharsPerLine)
        }
        let sourceHeight = CGFloat(min(6, wrappedLines)) * 18 + 24
        return max(120, sourceHeight + 60)
    }

    private func ensurePanel() -> SelectionFloatingPanel {
        if let panel { return panel }

        let rootView = SelectionTranslationPopoverView(
            viewModel: viewModel,
            controller: controller,
            popoverController: self
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear

        let panel = SelectionFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = hosting
        self.panel = panel
        return panel
    }

    private func position(_ panel: NSWindow, near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }

        let size = panel.frame.size
        var x = point.x + 12
        var y = point.y - size.height - 16

        if x + size.width > visible.maxX - 8 {
            x = visible.maxX - size.width - 8
        }
        if x < visible.minX + 8 {
            x = visible.minX + 8
        }
        if y < visible.minY + 8 {
            y = point.y + 18
        }
        if y + size.height > visible.maxY - 8 {
            y = visible.maxY - size.height - 8
        }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private final class SelectionFloatingPanel: NSPanel {
    var isPinned = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class WindowDragHandleView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragHandleView {
        WindowDragHandleView()
    }

    func updateNSView(_ nsView: WindowDragHandleView, context: Context) {}
}

private struct BodyHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct BannerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct SelectionTranslationPopoverView: View {
    @ObservedObject var viewModel: TranslationViewModel
    let controller: AppController
    unowned let popoverController: SelectionTranslationPopoverController
    @ObservedObject private var i18n = LocalizationManager.shared
    @State private var isPinned = false
    @State private var isModelPopoverOpen = false
    @State private var modelSearchText = ""
    @State private var measuredBodyHeight: CGFloat = 120
    @State private var measuredBannerHeight: CGFloat = 0

    private var theme: TideTheme { controller.currentTheme }

    private var languagePairLabel: String {
        let src: String
        if viewModel.selectedSource == TranslationLanguage.autoCode {
            src = viewModel.detectedSource?.localizedName ?? L10n.t("translation.autoDetect")
        } else {
            src = TranslationLanguage.localizedDisplayName(for: viewModel.selectedSource)
        }
        let dst = TranslationLanguage.localizedDisplayName(for: viewModel.selectedTarget)
        return "\(src) → \(dst)"
    }

    private var groupedModels: [(providerName: String, items: [ResolvedModelOption])] {
        let query = modelSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = viewModel.availableModels.filter { option in
            guard !query.isEmpty else { return true }
            return option.providerName.lowercased().contains(query) ||
                option.modelDisplayName.lowercased().contains(query) ||
                option.ref.modelID.lowercased().contains(query)
        }
        var groups: [(String, [ResolvedModelOption])] = []
        var indexByName: [String: Int] = [:]
        for item in filtered {
            if let idx = indexByName[item.providerName] {
                groups[idx].1.append(item)
            } else {
                indexByName[item.providerName] = groups.count
                groups.append((item.providerName, [item]))
            }
        }
        return groups
    }

    private var dimensions: (width: CGFloat, maxBodyHeight: CGFloat) {
        SelectionTranslationPopoverController.preferredDimensions(for: viewModel.sourceText)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle().fill(theme.appBorder).frame(height: 1)

            if let banner = viewModel.bannerMessage {
                bannerBar(banner)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: BannerHeightKey.self, value: geo.size.height + 1)
                        }
                    )
                Rectangle().fill(theme.appBorder).frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(viewModel.sourceText)
                            .font(theme.font(size: 12.5))
                            .foregroundColor(theme.appMuted)
                            .lineLimit(viewModel.sourceText.count > 160 ? 6 : 4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Rectangle().fill(theme.appBorder.opacity(0.6)).frame(height: 1)
                    }

                    if viewModel.availableModels.isEmpty && viewModel.translatedText.isEmpty {
                        emptyModelState
                    } else if let pending = viewModel.pendingConsent {
                        inlineConsentView(pending)
                    } else {
                        targetContent
                    }

                    DictionaryView(
                        state: viewModel.dictionaryState,
                        theme: theme,
                        onRetry: { viewModel.retryDictionaryOnly() }
                    )
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: BodyHeightKey.self, value: geo.size.height)
                    }
                )
            }
            .frame(maxHeight: dimensions.maxBodyHeight)

            Rectangle().fill(theme.appBorder).frame(height: 1)
            footerBar
        }
        .frame(width: dimensions.width)
        .foregroundColor(theme.appText)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.appSurface)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.appBorder, lineWidth: 1)
        )
        .onPreferenceChange(BodyHeightKey.self) { height in
            measuredBodyHeight = height
            popoverController.updateContentHeight(height, bannerHeight: measuredBannerHeight)
        }
        .onPreferenceChange(BannerHeightKey.self) { height in
            measuredBannerHeight = height
            popoverController.updateContentHeight(measuredBodyHeight, bannerHeight: height)
        }
        .onChange(of: viewModel.bannerMessage) { newValue in
            if newValue == nil {
                measuredBannerHeight = 0
                popoverController.updateContentHeight(measuredBodyHeight, bannerHeight: 0)
            }
        }
        .onExitCommand {
            if isModelPopoverOpen {
                isModelPopoverOpen = false
            } else {
                popoverController.close()
            }
        }
        .background(
            Button("") {
                viewModel.copyTranslation()
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .opacity(0)
            .allowsHitTesting(false)
        )
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "character.bubble")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.accent)
                Text(languagePairLabel)
                    .font(theme.font(size: 12, weight: .medium))
                    .foregroundColor(theme.appText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .allowsHitTesting(false)

            headerIconButton(
                systemName: isPinned ? "pin.fill" : "pin",
                isActive: isPinned,
                help: L10n.t("translation.popover.pin")
            ) {
                isPinned.toggle()
                popoverController.togglePin()
            }
            headerIconButton(
                systemName: "arrow.up.left.and.arrow.down.right",
                isActive: false,
                help: L10n.t("translation.popover.expand")
            ) {
                popoverController.expandToMainWindow()
            }
            headerIconButton(
                systemName: "xmark",
                isActive: false,
                help: L10n.t("translation.popover.close")
            ) {
                popoverController.close()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(
            ZStack {
                theme.appSidebar.opacity(0.6)
                WindowDragHandle()
            }
        )
    }

    private func headerIconButton(systemName: String, isActive: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(isActive ? theme.accent : theme.appMuted)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isActive ? theme.accent.opacity(0.14) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .pointerCursor()
    }

    private func bannerBar(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundColor(theme.accent)
            Text(message)
                .font(theme.font(size: 11.5))
                .foregroundColor(theme.appText)
                .lineLimit(3)
            Spacer()
            if viewModel.showAccessibilityButton {
                Button(L10n.t("translation.ax.openSettings")) {
                    SelectionReader.promptAccessibilityPermission()
                    SelectionReader.openAccessibilitySettings()
                }
                .buttonStyle(.plain)
                .font(theme.font(size: 11, weight: .semibold))
                .foregroundColor(theme.accent)
                .pointerCursor()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.accent.opacity(0.10))
    }

    private var emptyModelState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("translation.noModelTitle"))
                .font(theme.font(size: 13, weight: .semibold))
            Text(L10n.t("translation.noModelDesc"))
                .font(theme.font(size: 11.5))
                .foregroundColor(theme.appMuted)
            StyledButton(
                title: L10n.t("translation.configureProvider"),
                systemImage: "slider.horizontal.3",
                variant: .primary,
                theme: theme,
                height: 26
            ) {
                popoverController.close()
                controller.openSettings(initialSection: .aiProviders)
            }
        }
    }

    private func inlineConsentView(_ prompt: PendingConsentPrompt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("translation.consent.title"))
                .font(theme.font(size: 13, weight: .semibold))
            Text(L10n.f("translation.consent.body", prompt.providerName, prompt.host, prompt.modelLabel))
                .font(theme.font(size: 11.5))
                .foregroundColor(theme.appMuted)
            HStack(spacing: 8) {
                StyledButton(title: L10n.t("translation.consent.allow"), variant: .primary, theme: theme, height: 26) {
                    viewModel.confirmPendingConsent()
                }
                StyledButton(title: L10n.t("translation.consent.decline"), variant: .secondary, theme: theme, height: 26) {
                    viewModel.declinePendingConsent()
                }
            }
        }
    }

    private var targetContent: some View {
        Group {
            if viewModel.translatedText.isEmpty {
                if case .requesting = viewModel.status {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.t("translation.status.translating"))
                            .font(theme.font(size: 12.5))
                            .foregroundColor(theme.appMuted)
                    }
                } else if case .failed(let msg) = viewModel.status {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(msg)
                            .font(theme.font(size: 12))
                            .foregroundColor(theme.danger)
                        Button(L10n.t("common.retry")) {
                            viewModel.triggerTranslateNow()
                        }
                        .buttonStyle(.plain)
                        .font(theme.font(size: 11.5, weight: .semibold))
                        .foregroundColor(theme.accent)
                        .pointerCursor()
                    }
                } else if viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(L10n.t("translation.popover.emptyHint"))
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.appMuted)
                }
            } else {
                Text(viewModel.translatedText)
                    .font(.system(size: 14))
                    .foregroundColor(theme.appText)
                    .textSelection(.enabled)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                isModelPopoverOpen.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10))
                        .foregroundColor(theme.accent)
                    Text(viewModel.selectedModelOption?.modelDisplayName ?? L10n.t("translation.selectModel"))
                        .font(theme.font(size: 11, weight: .medium))
                        .foregroundColor(theme.appText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundColor(theme.appMuted)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(theme.appControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(theme.appBorder, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help(viewModel.selectedModelOption?.label ?? L10n.t("translation.selectModel"))
            .pointerCursor()
            .popover(isPresented: $isModelPopoverOpen, arrowEdge: .bottom) {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundColor(theme.appMuted)
                        TextField(L10n.t("translation.searchModels"), text: $modelSearchText)
                            .textFieldStyle(.plain)
                            .font(theme.font(size: 12))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    Rectangle().fill(theme.appBorder).frame(height: 1)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(groupedModels, id: \.providerName) { group in
                                Text(group.providerName)
                                    .font(theme.font(size: 10, weight: .semibold))
                                    .foregroundColor(theme.appMuted)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 6)
                                    .padding(.bottom, 2)
                                ForEach(group.items) { option in
                                    Button {
                                        viewModel.selectModel(option.ref)
                                        isModelPopoverOpen = false
                                    } label: {
                                        HStack {
                                            Text(option.modelDisplayName)
                                                .font(theme.font(size: 11.5))
                                                .foregroundColor(option.ref == viewModel.selectedModel ? theme.appNavActiveText : theme.appText)
                                                .lineLimit(1)
                                            Spacer()
                                            if option.ref == viewModel.selectedModel {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundColor(theme.accent)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(option.ref == viewModel.selectedModel ? theme.appNavActive : Color.clear)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help(option.label)
                                    .pointerCursor()
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 220)
                }
                .frame(width: 300)
                .background(theme.appSurface)
            }

            Spacer()

            if viewModel.copiedToast {
                Text(L10n.t("translation.copied"))
                    .font(theme.font(size: 11, weight: .medium))
                    .foregroundColor(theme.accent)
            } else if viewModel.status.isBusy {
                ProgressView().controlSize(.small)
            } else if case .failed = viewModel.status {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundColor(theme.danger)
            } else if let usage = viewModel.lastUsage, !usage.formattedSummary.isEmpty {
                Text(usage.formattedSummary)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundColor(theme.appMuted)
                    .lineLimit(1)
                    .help(usage.formattedDetail)
            }

            Button {
                viewModel.copyTranslation()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10))
                    Text(L10n.t("action.copy"))
                        .font(theme.font(size: 11, weight: .medium))
                }
                .foregroundColor(viewModel.translatedText.isEmpty ? theme.appMuted.opacity(0.45) : theme.appText)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(theme.appControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(theme.appBorder, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.translatedText.isEmpty)
            .pointerCursor(enabled: !viewModel.translatedText.isEmpty)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(theme.appSidebar.opacity(0.6))
    }
}
