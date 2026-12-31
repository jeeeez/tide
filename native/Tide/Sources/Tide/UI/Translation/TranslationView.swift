import SwiftUI

struct TranslationView: View {
    @ObservedObject var viewModel: TranslationViewModel
    let controller: AppController
    @ObservedObject private var i18n = LocalizationManager.shared
    @State private var isModelPopoverOpen = false
    @State private var modelSearchText = ""

    private var theme: TideTheme { controller.currentTheme }

    private var sourceOptions: [SelectOption<String>] {
        let detectedLabel: String
        if let d = viewModel.detectedSource {
            detectedLabel = "\(L10n.t("translation.autoDetect")) · \(d.localizedName)"
        } else {
            detectedLabel = L10n.t("translation.autoDetect")
        }
        return [SelectOption(value: TranslationLanguage.autoCode, label: detectedLabel)] +
            TranslationLanguage.allCases.map { SelectOption(value: $0.rawValue, label: $0.localizedName) }
    }

    private var targetOptions: [SelectOption<String>] {
        TranslationLanguage.allCases.map { SelectOption(value: $0.rawValue, label: $0.localizedName) }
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

    var body: some View {
        HStack(spacing: 0) {
            if viewModel.isHistoryVisible {
                HistoryView(viewModel: viewModel, theme: theme)
                    .frame(width: 260)
                Rectangle().fill(theme.appBorder).frame(width: 1)
            }

            VStack(spacing: 0) {
                topBar
                Rectangle().fill(theme.appBorder).frame(height: 1)

                if let banner = viewModel.bannerMessage {
                    bannerBar(message: banner)
                    Rectangle().fill(theme.appBorder).frame(height: 1)
                }

                if viewModel.showHistoryOnboarding {
                    historyOnboardingBar
                    Rectangle().fill(theme.appBorder).frame(height: 1)
                }

                languageBar
                Rectangle().fill(theme.appBorder).frame(height: 1)

                HStack(spacing: 0) {
                    sourcePane
                    Rectangle().fill(theme.appBorder).frame(width: 1)
                    targetPane
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Rectangle().fill(theme.appBorder).frame(height: 1)
                footerBar
            }
        }
        .foregroundColor(theme.appText)
        .background(theme.appSurface)
        .onExitCommand {
            if isModelPopoverOpen {
                isModelPopoverOpen = false
            } else if viewModel.isHistoryVisible {
                viewModel.isHistoryVisible = false
            } else if viewModel.status.isBusy || viewModel.status == .debouncing {
                viewModel.stopCurrentWork()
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
        .sheet(item: $viewModel.pendingConsent) { prompt in
            consentSheet(prompt)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "character.bubble")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(theme.accent)
            Text(L10n.t("translation.windowTitle"))
                .font(theme.font(size: 13.5, weight: .semibold))
            Spacer()
            StyledIconButton(
                systemImage: "clock.arrow.circlepath",
                theme: theme,
                size: 28,
                helpText: L10n.t("history.title")
            ) {
                viewModel.isHistoryVisible.toggle()
                if viewModel.isHistoryVisible {
                    viewModel.loadHistory()
                }
            }
            StyledIconButton(
                systemImage: "gearshape",
                theme: theme,
                size: 28,
                helpText: L10n.t("translation.openSettings")
            ) {
                controller.openSettings(initialSection: .translation)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(theme.appSidebar.opacity(0.45))
    }

    private func bannerBar(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundColor(theme.accent)
            Text(message)
                .font(theme.font(size: 11.5))
                .foregroundColor(theme.appText)
                .lineLimit(2)
            Spacer()
            if viewModel.showAccessibilityButton {
                Button(L10n.t("translation.ax.openSettings")) {
                    SelectionReader.promptAccessibilityPermission()
                    SelectionReader.openAccessibilitySettings()
                }
                .buttonStyle(.plain)
                .font(theme.font(size: 11.5, weight: .semibold))
                .foregroundColor(theme.accent)
                .pointerCursor()
            }
            Button {
                viewModel.bannerMessage = nil
                viewModel.showAccessibilityButton = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.appMuted)
            }
            .buttonStyle(.plain)
            .pointerCursor()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.accent.opacity(0.10))
    }

    private var historyOnboardingBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.badge.questionmark")
                .font(.system(size: 12))
                .foregroundColor(theme.appMuted)
            Text(L10n.t("history.onboardingPrompt"))
                .font(theme.font(size: 11.5))
                .foregroundColor(theme.appText)
                .lineLimit(2)
            Spacer()
            Button(L10n.t("history.onboardingSkip")) {
                viewModel.decideHistoryOnboarding(enable: false)
            }
            .buttonStyle(.plain)
            .font(theme.font(size: 11.5))
            .foregroundColor(theme.appMuted)
            .pointerCursor()
            Button(L10n.t("history.onboardingEnable")) {
                viewModel.decideHistoryOnboarding(enable: true)
            }
            .buttonStyle(.plain)
            .font(theme.font(size: 11.5, weight: .semibold))
            .foregroundColor(theme.accent)
            .pointerCursor()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.appControl.opacity(0.6))
    }

    private var languageBar: some View {
        HStack(spacing: 10) {
            StyledSelect(
                selection: Binding(
                    get: { viewModel.selectedSource },
                    set: { viewModel.selectSource($0) }
                ),
                options: sourceOptions,
                theme: theme,
                height: 30
            )
            .frame(maxWidth: 230)

            Spacer()

            Button {
                viewModel.swapLanguagesAndText()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(viewModel.canSwap ? theme.appText : theme.appMuted.opacity(0.45))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.appControl)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(theme.appBorder, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canSwap)
            .help(L10n.t("translation.swap"))
            .pointerCursor(enabled: viewModel.canSwap)

            Spacer()

            HStack(spacing: 6) {
                if viewModel.isTargetManuallyPinned && viewModel.selectedSource == TranslationLanguage.autoCode {
                    Button(L10n.t("translation.restoreAuto")) {
                        viewModel.restoreAutoTarget()
                    }
                    .buttonStyle(.plain)
                    .font(theme.font(size: 10.5))
                    .foregroundColor(theme.accent)
                    .pointerCursor()
                }
                StyledSelect(
                    selection: Binding(
                        get: { viewModel.selectedTarget },
                        set: { viewModel.selectTarget($0) }
                    ),
                    options: targetOptions,
                    theme: theme,
                    height: 30
                )
                .frame(maxWidth: 180)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(theme.appSurface)
    }

    private var sourcePane: some View {
        VStack(spacing: 0) {
            SourceTextEditor(
                text: $viewModel.sourceText,
                theme: theme,
                placeholder: L10n.t("translation.sourcePlaceholder"),
                onComposingChange: { viewModel.handleComposingChange($0) },
                onSubmitShortcut: { viewModel.triggerTranslateNow() },
                onUserTextChange: { viewModel.handleSourceChanged() },
                focusToken: viewModel.focusToken
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 10) {
                Button {
                    viewModel.clearAll()
                } label: {
                    Text(L10n.t("translation.clear"))
                        .font(theme.font(size: 11.5))
                        .foregroundColor(viewModel.sourceText.isEmpty ? theme.appMuted.opacity(0.45) : theme.appMuted)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.sourceText.isEmpty)
                .pointerCursor(enabled: !viewModel.sourceText.isEmpty)

                Spacer()

                Text(L10n.f("translation.charCount", viewModel.characterCount))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(viewModel.isOverCharacterLimit ? theme.danger : theme.appMuted)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var targetPane: some View {
        VStack(spacing: 0) {
            if viewModel.availableModels.isEmpty && viewModel.translatedText.isEmpty {
                emptyProviderState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if viewModel.translatedText.isEmpty {
                            targetPlaceholder
                        } else {
                            Text(viewModel.translatedText)
                                .font(.system(size: 15))
                                .foregroundColor(theme.appText)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineSpacing(4)
                        }

                        if viewModel.isHistoryNoticeUnavailableModel {
                            Text(L10n.t("history.modelUnavailable"))
                                .font(theme.font(size: 11))
                                .foregroundColor(theme.danger)
                        }

                        DictionaryView(
                            state: viewModel.dictionaryState,
                            theme: theme,
                            onRetry: { viewModel.retryDictionaryOnly() }
                        )
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack(spacing: 10) {
                if viewModel.showNonStreamingRetry {
                    Button(L10n.t("translation.retryNonStreaming")) {
                        viewModel.triggerTranslateNow(forceNonStream: true)
                    }
                    .buttonStyle(.plain)
                    .font(theme.font(size: 11.5, weight: .medium))
                    .foregroundColor(theme.accent)
                    .pointerCursor()
                }

                Spacer()

                if viewModel.copiedToast {
                    Text(L10n.t("translation.copied"))
                        .font(theme.font(size: 11.5, weight: .medium))
                        .foregroundColor(theme.accent)
                }

                Button(L10n.t("translation.retranslate")) {
                    viewModel.triggerTranslateNow()
                }
                .buttonStyle(.plain)
                .font(theme.font(size: 11.5))
                .foregroundColor(canRetranslate ? theme.appText : theme.appMuted.opacity(0.45))
                .disabled(!canRetranslate)
                .pointerCursor(enabled: canRetranslate)

                Button {
                    viewModel.copyTranslation()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10.5))
                        Text(L10n.t("action.copy"))
                    }
                    .font(theme.font(size: 11.5, weight: .medium))
                    .foregroundColor(viewModel.translatedText.isEmpty ? theme.appMuted.opacity(0.45) : theme.appText)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.translatedText.isEmpty)
                .help("⌘⇧C")
                .pointerCursor(enabled: !viewModel.translatedText.isEmpty)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.appSidebar.opacity(0.22))
    }

    private var canRetranslate: Bool {
        !viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            viewModel.selectedModel != nil &&
            !viewModel.isOverCharacterLimit
    }

    private var targetPlaceholder: some View {
        Group {
            if case .requesting = viewModel.status {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("translation.status.translating"))
                        .font(theme.font(size: 13))
                        .foregroundColor(theme.appMuted)
                }
            } else if case .failed(let msg) = viewModel.status {
                VStack(alignment: .leading, spacing: 8) {
                    Text(msg)
                        .font(theme.font(size: 13))
                        .foregroundColor(theme.danger)
                    Button(L10n.t("common.retry")) {
                        viewModel.triggerTranslateNow()
                    }
                    .buttonStyle(.plain)
                    .font(theme.font(size: 12, weight: .semibold))
                    .foregroundColor(theme.accent)
                    .pointerCursor()
                }
            } else {
                Text(L10n.t("translation.targetPlaceholder"))
                    .font(theme.font(size: 14))
                    .foregroundColor(theme.appMuted.opacity(0.65))
            }
        }
    }

    private var emptyProviderState: some View {
        VStack(spacing: 12) {
            Image(systemName: "cpu")
                .font(.system(size: 26))
                .foregroundColor(theme.appMuted.opacity(0.65))
            Text(L10n.t("translation.noModelTitle"))
                .font(theme.font(size: 14, weight: .semibold))
                .foregroundColor(theme.appText)
            Text(L10n.t("translation.noModelDesc"))
                .font(theme.font(size: 12))
                .foregroundColor(theme.appMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
            StyledButton(
                title: L10n.t("translation.configureProvider"),
                systemImage: "slider.horizontal.3",
                variant: .primary,
                theme: theme,
                height: 30
            ) {
                controller.openSettings(initialSection: .aiProviders)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            modelSelectorButton

            Spacer()

            if let usage = viewModel.lastUsage, !usage.formattedSummary.isEmpty {
                Text(usage.formattedSummary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(theme.appMuted)
                    .help(usage.formattedDetail)
            }

            Text(viewModel.statusLabel)
                .font(theme.font(size: 11.5))
                .foregroundColor({
                    if case .failed = viewModel.status { return theme.danger }
                    return theme.appMuted
                }())
                .lineLimit(1)
                .truncationMode(.tail)

            if viewModel.status.isBusy || viewModel.status == .debouncing {
                StyledButton(
                    title: L10n.t("translation.stop"),
                    systemImage: "stop.fill",
                    variant: .secondary,
                    theme: theme,
                    height: 28
                ) {
                    viewModel.stopCurrentWork()
                }
            } else {
                StyledButton(
                    title: L10n.t("translation.translateAction"),
                    variant: .primary,
                    theme: theme,
                    height: 28,
                    isDisabled: !canRetranslate
                ) {
                    viewModel.triggerTranslateNow()
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(theme.appSidebar.opacity(0.45))
    }

    private var modelSelectorButton: some View {
        Button {
            isModelPopoverOpen.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundColor(theme.accent)
                Text(viewModel.selectedModelOption?.label ?? L10n.t("translation.selectModel"))
                    .font(theme.font(size: 12, weight: .medium))
                    .foregroundColor(theme.appText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(theme.appMuted)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.appControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(theme.appBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .popover(isPresented: $isModelPopoverOpen, arrowEdge: .top) {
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
                .padding(.vertical, 8)
                Rectangle().fill(theme.appBorder).frame(height: 1)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if groupedModels.isEmpty {
                            Text(L10n.t("translation.noModelShort"))
                                .font(theme.font(size: 12))
                                .foregroundColor(theme.appMuted)
                                .padding(12)
                        } else {
                            ForEach(groupedModels, id: \.providerName) { group in
                                Text(group.providerName)
                                    .font(theme.font(size: 10.5, weight: .semibold))
                                    .foregroundColor(theme.appMuted)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 8)
                                    .padding(.bottom, 2)
                                ForEach(group.items) { option in
                                    Button {
                                        viewModel.selectModel(option.ref)
                                        isModelPopoverOpen = false
                                    } label: {
                                        HStack {
                                            Text(option.needsDisambiguation ? "\(option.modelDisplayName) (\(option.ref.modelID))" : option.modelDisplayName)
                                                .font(theme.font(size: 12))
                                                .foregroundColor(option.ref == viewModel.selectedModel ? theme.appNavActiveText : theme.appText)
                                                .lineLimit(1)
                                            Spacer()
                                            if option.ref == viewModel.selectedModel {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 10.5, weight: .bold))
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
                                    .pointerCursor()
                                }
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 260)

                Rectangle().fill(theme.appBorder).frame(height: 1)
                Button {
                    isModelPopoverOpen = false
                    controller.openSettings(initialSection: .aiProviders)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11))
                        Text(L10n.t("translation.manageProviders"))
                            .font(theme.font(size: 12))
                        Spacer()
                    }
                    .foregroundColor(theme.appText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
            .frame(width: 300)
            .background(theme.appSurface)
        }
    }

    private func consentSheet(_ prompt: PendingConsentPrompt) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("translation.consent.title"))
                .font(theme.font(size: 16, weight: .semibold))
            Text(L10n.f("translation.consent.body", prompt.providerName, prompt.host, prompt.modelLabel))
                .font(theme.font(size: 12.5))
                .foregroundColor(theme.appMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.t("translation.consent.billingNote"))
                .font(theme.font(size: 11.5))
                .foregroundColor(theme.appMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                StyledButton(
                    title: L10n.t("translation.consent.decline"),
                    variant: .secondary,
                    theme: theme,
                    height: 30
                ) {
                    viewModel.declinePendingConsent()
                }
                StyledButton(
                    title: L10n.t("translation.consent.allow"),
                    variant: .primary,
                    theme: theme,
                    height: 30
                ) {
                    viewModel.confirmPendingConsent()
                }
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(theme.appSurface)
    }
}
