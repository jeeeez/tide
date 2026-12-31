import ApplicationServices
import SwiftUI

struct TranslationSettingsView: View {
    @Binding var draft: TideConfig
    let theme: TideTheme

    @State private var showClearHistoryConfirm = false
    @State private var historyActionMessage = ""
    @State private var isAccessibilityTrusted = AXIsProcessTrusted()

    private var translation: TranslationConfig {
        draft.translation ?? TranslationConfig()
    }

    private var enabledModelOptions: [SelectOption<String>] {
        let models = ProviderRegistry.enabledModels(in: draft.aiProviders ?? [])
        return [SelectOption(value: "", label: L10n.t("translation.settings.firstAvailable"))] +
            models.map { option in
                SelectOption(value: encodeRef(option.ref), label: option.label)
            }
    }

    private var shortcutConflict: Bool {
        let qcShortcut = draft.quickCommand?.shortcut ?? "CommandOrControl+Shift+Space"
        let trShortcut = translation.effectiveSelectionShortcut
        guard !trShortcut.isEmpty else { return false }
        return HotKeyManager.areConflicting(qcShortcut, trShortcut)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                sectionCard(title: L10n.t("translation.settings.shortcutSection")) {
                    StyledField(label: L10n.t("translation.settings.selectionShortcut"), theme: theme) {
                        HStack(spacing: 8) {
                            ShortcutRecorderField(
                                shortcut: Binding(
                                    get: { translation.effectiveSelectionShortcut },
                                    set: {
                                        ensureTranslation()
                                        draft.translation?.selectionShortcut = $0
                                    }
                                ),
                                theme: theme
                            ) { recording in
                                if recording {
                                    AppController.shared.suspendShortcut()
                                } else {
                                    AppController.shared.resumeShortcut()
                                }
                            }

                            StyledButton(
                                title: L10n.t("translation.clear"),
                                variant: .secondary,
                                theme: theme,
                                height: 34,
                                isDisabled: translation.effectiveSelectionShortcut.isEmpty
                            ) {
                                ensureTranslation()
                                draft.translation?.selectionShortcut = ""
                            }
                        }
                    }

                    if shortcutConflict {
                        Text(L10n.t("translation.settings.shortcutConflict"))
                            .font(theme.font(size: 11.5))
                            .foregroundColor(theme.danger)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: isAccessibilityTrusted ? "checkmark.shield" : "exclamationmark.shield")
                            .foregroundColor(isAccessibilityTrusted ? theme.accent : theme.appMuted)
                        Text(isAccessibilityTrusted ? L10n.t("translation.ax.granted") : L10n.t("translation.ax.notGranted"))
                            .font(theme.font(size: 12))
                            .foregroundColor(theme.appMuted)
                        Spacer()
                        StyledButton(
                            title: L10n.t("translation.ax.openSettings"),
                            variant: .secondary,
                            theme: theme,
                            height: 28
                        ) {
                            SelectionReader.promptAccessibilityPermission()
                            SelectionReader.openAccessibilitySettings()
                        }
                    }
                }

                sectionCard(title: L10n.t("translation.settings.languageSection")) {
                    HStack(spacing: 12) {
                        StyledField(label: L10n.t("translation.settings.primaryTarget"), theme: theme) {
                            StyledSelect(
                                selection: Binding(
                                    get: { translation.effectivePrimaryTarget.rawValue },
                                    set: {
                                        ensureTranslation()
                                        draft.translation?.primaryTarget = $0
                                    }
                                ),
                                options: TranslationLanguage.allCases.map { SelectOption(value: $0.rawValue, label: $0.localizedName) },
                                theme: theme
                            )
                        }

                        StyledField(label: L10n.t("translation.settings.secondaryTarget"), theme: theme) {
                            StyledSelect(
                                selection: Binding(
                                    get: { translation.effectiveSecondaryTarget.rawValue },
                                    set: {
                                        ensureTranslation()
                                        draft.translation?.secondaryTarget = $0
                                    }
                                ),
                                options: TranslationLanguage.allCases.map { SelectOption(value: $0.rawValue, label: $0.localizedName) },
                                theme: theme
                            )
                        }
                    }

                    switchRow(
                        title: L10n.t("translation.settings.autoTranslate"),
                        isOn: Binding(
                            get: { translation.effectiveAutoTranslate },
                            set: {
                                ensureTranslation()
                                draft.translation?.autoTranslate = $0
                            }
                        )
                    )

                    StyledField(label: L10n.t("translation.settings.debounceMs"), theme: theme) {
                        StyledNumberField(
                            placeholder: "500",
                            value: Binding(
                                get: { translation.debounceMs ?? TranslationConfig.defaultDebounceMs },
                                set: {
                                    ensureTranslation()
                                    if let v = $0 {
                                        draft.translation?.debounceMs = min(2000, max(200, v))
                                    } else {
                                        draft.translation?.debounceMs = nil
                                    }
                                }
                            ),
                            theme: theme,
                            minValue: 200
                        )
                        .frame(width: 160)
                    }
                }

                sectionCard(title: L10n.t("translation.settings.modelSection")) {
                    StyledField(label: L10n.t("translation.settings.defaultModel"), theme: theme) {
                        StyledSelect(
                            selection: Binding(
                                get: { translation.defaultModel.map(encodeRef) ?? "" },
                                set: {
                                    ensureTranslation()
                                    let decoded = decodeRef($0)
                                    draft.translation?.defaultModel = decoded
                                    LastModelStore.clear()
                                }
                            ),
                            options: enabledModelOptions,
                            theme: theme
                        )
                    }

                    switchRow(
                        title: L10n.t("translation.settings.rememberLastModel"),
                        isOn: Binding(
                            get: { translation.effectiveRememberLastModel },
                            set: {
                                ensureTranslation()
                                draft.translation?.rememberLastModel = $0
                            }
                        )
                    )

                    switchRow(
                        title: L10n.t("translation.settings.stream"),
                        isOn: Binding(
                            get: { translation.effectiveStream },
                            set: {
                                ensureTranslation()
                                draft.translation?.stream = $0
                            }
                        )
                    )

                    StyledField(label: L10n.t("translation.settings.styleInstruction"), theme: theme) {
                        VStack(alignment: .leading, spacing: 6) {
                            StyledTextArea(
                                text: Binding(
                                    get: { translation.styleInstruction ?? "" },
                                    set: {
                                        ensureTranslation()
                                        draft.translation?.styleInstruction = $0
                                    }
                                ),
                                theme: theme,
                                minHeight: 68
                            )
                            HStack {
                                Text(L10n.t("translation.settings.styleHint"))
                                    .font(theme.font(size: 11))
                                    .foregroundColor(theme.appMuted)
                                Spacer()
                                Button(L10n.t("common.reset")) {
                                    ensureTranslation()
                                    draft.translation?.styleInstruction = ""
                                }
                                .buttonStyle(.plain)
                                .font(theme.font(size: 11, weight: .medium))
                                .foregroundColor(theme.accent)
                                .pointerCursor()
                            }
                        }
                    }
                }

                sectionCard(title: L10n.t("translation.settings.dictionaryHistorySection")) {
                    switchRow(
                        title: L10n.t("translation.settings.dictionaryEnabled"),
                        isOn: Binding(
                            get: { translation.effectiveDictionaryEnabled },
                            set: {
                                ensureTranslation()
                                draft.translation?.dictionaryEnabled = $0
                            }
                        )
                    )

                    Text(L10n.t("translation.settings.dictionaryCostHint"))
                        .font(theme.font(size: 11))
                        .foregroundColor(theme.appMuted)

                    Rectangle().fill(theme.appBorder).frame(height: 1)

                    switchRow(
                        title: L10n.t("translation.settings.historyEnabled"),
                        isOn: Binding(
                            get: { translation.effectiveHistoryEnabled },
                            set: {
                                ensureTranslation()
                                draft.translation?.historyEnabled = $0
                                if $0 {
                                    LastModelStore.hasDecidedHistory = true
                                } else {
                                    Task { await TranslationHistoryStore.shared.bumpGeneration() }
                                }
                            }
                        )
                    )

                    Text(L10n.t("translation.settings.historyPrivacyHint"))
                        .font(theme.font(size: 11))
                        .foregroundColor(theme.appMuted)

                    HStack(spacing: 12) {
                        StyledField(label: L10n.t("translation.settings.historyLimit"), theme: theme) {
                            StyledNumberField(
                                placeholder: "200",
                                value: Binding(
                                    get: { translation.historyLimit ?? TranslationConfig.defaultHistoryLimit },
                                    set: {
                                        ensureTranslation()
                                        draft.translation?.historyLimit = $0.map { min(1000, max(10, $0)) }
                                    }
                                ),
                                theme: theme,
                                minValue: 10
                            )
                            .frame(width: 140)
                        }
                        Spacer()
                        StyledButton(
                            title: L10n.t("history.clear"),
                            systemImage: "trash",
                            variant: .danger,
                            theme: theme,
                            height: 30
                        ) {
                            showClearHistoryConfirm = true
                        }
                    }

                    if !historyActionMessage.isEmpty {
                        Text(historyActionMessage)
                            .font(theme.font(size: 11))
                            .foregroundColor(theme.accent)
                    }
                }
            }
            .padding(22)
        }
        .alert(L10n.t("history.clearTitle"), isPresented: $showClearHistoryConfirm) {
            Button(L10n.t("common.cancel"), role: .cancel) {}
            Button(L10n.t("history.clear"), role: .destructive) {
                Task {
                    try? await TranslationHistoryStore.shared.clearAll()
                    AppController.shared.refreshTranslationWindow()
                    historyActionMessage = L10n.t("history.cleared")
                }
            }
        } message: {
            Text(L10n.t("history.clearMessage"))
        }
        .onAppear {
            isAccessibilityTrusted = AXIsProcessTrusted()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isAccessibilityTrusted = AXIsProcessTrusted()
        }
    }

    private func switchRow(title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(theme.font(size: 13))
                .foregroundColor(theme.appText)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private func sectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(theme.font(size: 13.5, weight: .semibold))
                .foregroundColor(theme.appText)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: theme.appRadius, style: .continuous)
                .fill(theme.appSidebar.opacity(0.3))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.appRadius, style: .continuous)
                        .strokeBorder(theme.appBorder, lineWidth: 1)
                )
        )
    }

    private func ensureTranslation() {
        if draft.translation == nil {
            draft.translation = TranslationConfig()
        }
    }

    private func encodeRef(_ ref: ModelRef) -> String {
        "\(ref.providerID.uuidString)::\(ref.modelID)"
    }

    private func decodeRef(_ raw: String) -> ModelRef? {
        guard !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        // Expected UUID::modelID
        guard let range = raw.range(of: "::"),
              let pid = UUID(uuidString: String(raw[..<range.lowerBound]))
        else {
            _ = parts
            return nil
        }
        let modelID = String(raw[range.upperBound...])
        return modelID.isEmpty ? nil : ModelRef(providerID: pid, modelID: modelID)
    }
}
