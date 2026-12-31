import SwiftUI

struct AIProvidersSettingsView: View {
    @Binding var draft: TideConfig
    @Binding var pendingKeyChanges: [UUID: CredentialDraftChange]
    let theme: TideTheme

    @State private var selectedID: UUID?
    @State private var modelSearch = ""
    @State private var newModelID = ""
    @State private var isFetchingModels = false
    @State private var fetchTask: Task<Void, Never>?
    @State private var fetchStatusMessage = ""
    @State private var isFetchError = false
    @State private var testModelID = ""
    @State private var isTesting = false
    @State private var testStatusMessage = ""
    @State private var isTestError = false
    @State private var showDeleteConfirm = false
    @State private var keyInputText = ""

    private var providers: [AIProviderConfig] {
        draft.aiProviders ?? []
    }

    private var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return providers.firstIndex(where: { $0.id == selectedID })
    }

    var body: some View {
        HStack(spacing: 0) {
            providerList
            Rectangle().fill(theme.appBorder).frame(width: 1)
            providerEditor
        }
        .onAppear {
            if selectedID == nil {
                selectedID = providers.first?.id
            }
            syncEditorTransientState()
        }
        .onChange(of: selectedID) { _ in
            fetchTask?.cancel()
            fetchTask = nil
            isFetchingModels = false
            fetchStatusMessage = ""
            testStatusMessage = ""
            syncEditorTransientState()
        }
    }

    private var providerList: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 4) {
                    if providers.isEmpty {
                        Text(L10n.t("ai.providers.empty"))
                            .font(theme.font(size: 12))
                            .foregroundColor(theme.appMuted)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(providers) { provider in
                            Button {
                                selectedID = provider.id
                            } label: {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(provider.enabled ? theme.accent : theme.appMuted.opacity(0.4))
                                        .frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(provider.name.isEmpty ? provider.preset.displayName : provider.name)
                                            .font(theme.font(size: 12.5, weight: selectedID == provider.id ? .semibold : .regular))
                                            .foregroundColor(selectedID == provider.id ? theme.appNavActiveText : theme.appText)
                                            .lineLimit(1)
                                        Text(provider.preset.displayName)
                                            .font(theme.font(size: 10.5))
                                            .foregroundColor(theme.appMuted)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: max(5, theme.appRadius - 2), style: .continuous)
                                        .fill(selectedID == provider.id ? theme.appNavActive : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .pointerCursor()
                        }
                    }
                }
                .padding(10)
            }

            Rectangle().fill(theme.appBorder).frame(height: 1)

            HStack {
                StyledButton(
                    title: L10n.t("ai.providers.add"),
                    systemImage: "plus",
                    variant: .secondary,
                    theme: theme,
                    height: 30
                ) {
                    addProvider(preset: .openrouter)
                }
                Spacer()
            }
            .padding(10)
        }
        .frame(width: 220)
        .background(theme.appSidebar.opacity(0.35))
    }

    private var providerEditor: some View {
        Group {
            if let idx = selectedIndex {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        editorHeader(index: idx)
                        connectionFields(index: idx)
                        apiKeySection(index: idx)
                        modelsSection(index: idx)
                        connectionTestSection(index: idx)
                    }
                    .padding(20)
                }
                .alert(L10n.t("ai.providers.deleteTitle"), isPresented: $showDeleteConfirm) {
                    Button(L10n.t("common.cancel"), role: .cancel) {}
                    Button(L10n.t("common.delete"), role: .destructive) {
                        deleteProvider(at: idx)
                    }
                } message: {
                    let target = providers[idx]
                    let isDefault = draft.translation?.defaultModel?.providerID == target.id
                    Text(isDefault ? L10n.t("ai.providers.deleteDefaultMessage") : L10n.f("ai.providers.deleteMessage", target.name))
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "cpu")
                        .font(.system(size: 28))
                        .foregroundColor(theme.appMuted.opacity(0.55))
                    Text(L10n.t("ai.providers.emptyHint"))
                        .font(theme.font(size: 13))
                        .foregroundColor(theme.appMuted)
                    HStack(spacing: 8) {
                        StyledButton(title: "OpenRouter", systemImage: "plus", variant: .primary, theme: theme, height: 30) {
                            addProvider(preset: .openrouter)
                        }
                        StyledButton(title: "OpenAI", systemImage: "plus", variant: .secondary, theme: theme, height: 30) {
                            addProvider(preset: .openai)
                        }
                        StyledButton(title: L10n.t("ai.preset.custom"), systemImage: "plus", variant: .secondary, theme: theme, height: 30) {
                            addProvider(preset: .custom)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func editorHeader(index: Int) -> some View {
        HStack {
            Toggle(
                L10n.t("common.enabled"),
                isOn: Binding(
                    get: { draft.aiProviders?[index].enabled ?? true },
                    set: { draft.aiProviders?[index].enabled = $0 }
                )
            )
            .toggleStyle(.switch)
            .font(theme.font(size: 12.5, weight: .medium))

            Spacer()

            StyledButton(
                title: L10n.t("common.delete"),
                systemImage: "trash",
                variant: .danger,
                theme: theme,
                height: 28
            ) {
                showDeleteConfirm = true
            }
        }
    }

    private func connectionFields(index: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                StyledField(label: L10n.t("ai.field.name"), theme: theme) {
                    StyledTextField(
                        placeholder: "OpenRouter",
                        text: Binding(
                            get: { draft.aiProviders?[index].name ?? "" },
                            set: { draft.aiProviders?[index].name = $0 }
                        ),
                        theme: theme
                    )
                }

                StyledField(label: L10n.t("ai.field.preset"), theme: theme) {
                    StyledSelect(
                        selection: Binding(
                            get: { draft.aiProviders?[index].preset ?? .openrouter },
                            set: { newPreset in
                                draft.aiProviders?[index].preset = newPreset
                                if newPreset != .custom {
                                    draft.aiProviders?[index].baseURL = newPreset.defaultBaseURL
                                    draft.aiProviders?[index].auth = newPreset.defaultAuthMode
                                    if (draft.aiProviders?[index].name ?? "").isEmpty {
                                        draft.aiProviders?[index].name = newPreset.displayName
                                    }
                                }
                            }
                        ),
                        options: AIProviderPreset.allCases.map { SelectOption(value: $0, label: $0.displayName) },
                        theme: theme
                    )
                }
                .frame(width: 180)
            }

            HStack(spacing: 12) {
                StyledField(label: L10n.t("ai.field.baseURL"), theme: theme) {
                    StyledTextField(
                        placeholder: "https://openrouter.ai/api/v1",
                        text: Binding(
                            get: { draft.aiProviders?[index].baseURL ?? "" },
                            set: { draft.aiProviders?[index].baseURL = $0 }
                        ),
                        theme: theme,
                        monospaced: true
                    )
                }

                StyledField(label: L10n.t("ai.field.auth"), theme: theme) {
                    StyledSelect(
                        selection: Binding(
                            get: { draft.aiProviders?[index].auth ?? .bearer },
                            set: { draft.aiProviders?[index].auth = $0 }
                        ),
                        options: AIAuthMode.allCases.map { SelectOption(value: $0, label: $0.displayName) },
                        theme: theme
                    )
                }
                .frame(width: 180)
            }

            Text("\(L10n.t("ai.field.apiType")): OpenAI Compatible")
                .font(theme.font(size: 11))
                .foregroundColor(theme.appMuted)
        }
    }

    private func apiKeySection(index: Int) -> some View {
        let provider = providers[index]
        let pending = pendingKeyChanges[provider.id] ?? .unchanged
        let normalized = (try? ProviderRegistry.normalizeBaseURL(provider.baseURL).get()) ?? provider.baseURL
        let storedExists = ProviderCredentialStore.hasKey(providerID: provider.id, normalizedBaseURL: normalized)

        return StyledField(label: L10n.t("ai.field.apiKey"), theme: theme) {
            VStack(alignment: .leading, spacing: 6) {
                if provider.auth == .none {
                    Text(L10n.t("ai.auth.noneHint"))
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.appMuted)
                } else {
                    HStack(spacing: 8) {
                        SecureField(
                            storedExists && pending == .unchanged
                                ? L10n.t("ai.key.configuredPlaceholder")
                                : L10n.t("ai.key.enterPlaceholder"),
                            text: $keyInputText
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: max(5, theme.appRadius - 2), style: .continuous)
                                .fill(theme.appControl)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: max(5, theme.appRadius - 2), style: .continuous)
                                .strokeBorder(theme.appBorder, lineWidth: 1)
                        )
                        .onChange(of: keyInputText) { value in
                            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty {
                                if case .replace = pending {
                                    pendingKeyChanges[provider.id] = .unchanged
                                }
                            } else {
                                pendingKeyChanges[provider.id] = .replace(trimmed)
                            }
                        }

                        if storedExists || pending != .unchanged {
                            StyledButton(
                                title: L10n.t("ai.key.remove"),
                                variant: .secondary,
                                theme: theme,
                                height: 32
                            ) {
                                keyInputText = ""
                                pendingKeyChanges[provider.id] = .remove
                            }
                        }
                    }

                    Text(keyStatusHint(pending: pending, storedExists: storedExists))
                        .font(theme.font(size: 11))
                        .foregroundColor(theme.appMuted)
                }
            }
        }
    }

    private func keyStatusHint(pending: CredentialDraftChange, storedExists: Bool) -> String {
        switch pending {
        case .replace:
            return L10n.t("ai.key.statusReplace")
        case .remove:
            return L10n.t("ai.key.statusRemove")
        case .unchanged:
            return storedExists ? L10n.t("ai.key.statusConfigured") : L10n.t("ai.key.statusMissing")
        }
    }

    private func modelsSection(index: Int) -> some View {
        let provider = providers[index]
        let query = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredIndices = provider.models.indices.filter { idx in
            guard !query.isEmpty else { return true }
            let m = provider.models[idx]
            return m.id.lowercased().contains(query) || m.resolvedDisplayName.lowercased().contains(query)
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("ai.models.title"))
                    .font(theme.font(size: 13, weight: .semibold))
                Spacer()
                StyledButton(
                    title: isFetchingModels ? L10n.t("common.loading") : L10n.t("ai.models.fetch"),
                    systemImage: "arrow.triangle.2.circlepath",
                    variant: .secondary,
                    theme: theme,
                    height: 28,
                    isDisabled: isFetchingModels
                ) {
                    fetchModels(index: index)
                }
            }

            if !fetchStatusMessage.isEmpty {
                Text(fetchStatusMessage)
                    .font(theme.font(size: 11.5))
                    .foregroundColor(isFetchError ? theme.danger : theme.appMuted)
            }

            HStack(spacing: 8) {
                StyledTextField(
                    placeholder: L10n.t("ai.models.addPlaceholder"),
                    text: $newModelID,
                    theme: theme,
                    height: 30,
                    monospaced: true
                )
                StyledButton(
                    title: L10n.t("common.add"),
                    systemImage: "plus",
                    variant: .secondary,
                    theme: theme,
                    height: 30
                ) {
                    addManualModel(index: index)
                }
            }

            if provider.models.count > 4 {
                StyledTextField(
                    placeholder: L10n.t("ai.models.searchPlaceholder"),
                    text: $modelSearch,
                    theme: theme,
                    height: 28
                )
            }

            VStack(spacing: 4) {
                if filteredIndices.isEmpty {
                    Text(L10n.t("ai.models.empty"))
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.appMuted)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                } else {
                    ForEach(filteredIndices, id: \.self) { mIdx in
                        HStack(spacing: 8) {
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { draft.aiProviders?[index].models[mIdx].enabled ?? true },
                                    set: { draft.aiProviders?[index].models[mIdx].enabled = $0 }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.checkbox)

                            VStack(alignment: .leading, spacing: 2) {
                                TextField(
                                    provider.models[mIdx].id,
                                    text: Binding(
                                        get: { draft.aiProviders?[index].models[mIdx].displayName ?? "" },
                                        set: { draft.aiProviders?[index].models[mIdx].displayName = $0 }
                                    )
                                )
                                .textFieldStyle(.plain)
                                .font(theme.font(size: 12.5, weight: .medium))

                                Text(provider.models[mIdx].id)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(theme.appMuted)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Button {
                                draft.aiProviders?[index].models.remove(at: mIdx)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundColor(theme.appMuted)
                            }
                            .buttonStyle(.plain)
                            .pointerCursor()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.appControl.opacity(0.6))
                        )
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: theme.appRadius, style: .continuous)
                .fill(theme.appSidebar.opacity(0.3))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.appRadius, style: .continuous)
                        .strokeBorder(theme.appBorder, lineWidth: 1)
                )
        )
    }

    private func connectionTestSection(index: Int) -> some View {
        let provider = providers[index]
        let modelOptions = provider.models.map { SelectOption(value: $0.id, label: $0.resolvedDisplayName) }

        return VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("ai.test.title"))
                .font(theme.font(size: 13, weight: .semibold))
            Text(L10n.t("ai.test.costHint"))
                .font(theme.font(size: 11))
                .foregroundColor(theme.appMuted)

            HStack(spacing: 10) {
                StyledSelect(
                    selection: $testModelID,
                    options: modelOptions,
                    theme: theme,
                    height: 30
                )
                .frame(maxWidth: 280)
                .disabled(modelOptions.isEmpty)

                StyledButton(
                    title: isTesting ? L10n.t("common.loading") : L10n.t("ai.test.run"),
                    systemImage: "bolt.horizontal",
                    variant: .primary,
                    theme: theme,
                    height: 30,
                    isDisabled: isTesting || testModelID.isEmpty
                ) {
                    runConnectionTest(index: index)
                }
            }

            if !testStatusMessage.isEmpty {
                Text(testStatusMessage)
                    .font(theme.font(size: 11.5))
                    .foregroundColor(isTestError ? theme.danger : theme.accent)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: theme.appRadius, style: .continuous)
                .fill(theme.appSidebar.opacity(0.3))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.appRadius, style: .continuous)
                        .strokeBorder(theme.appBorder, lineWidth: 1)
                )
        )
        .onChange(of: provider.models) { newModels in
            if !newModels.contains(where: { $0.id == testModelID }) {
                testModelID = newModels.first(where: { $0.enabled })?.id ?? newModels.first?.id ?? ""
            }
        }
    }

    // MARK: - Actions

    private func addProvider(preset: AIProviderPreset) {
        let entry = AIProviderConfig(
            id: UUID(),
            name: preset == .custom ? "" : preset.displayName,
            preset: preset,
            apiType: .openaiCompatible,
            baseURL: preset.defaultBaseURL,
            auth: preset.defaultAuthMode,
            enabled: true,
            models: []
        )
        if draft.aiProviders == nil {
            draft.aiProviders = []
        }
        draft.aiProviders?.append(entry)
        selectedID = entry.id
    }

    private func deleteProvider(at index: Int) {
        let removed = providers[index]
        draft.aiProviders?.remove(at: index)
        pendingKeyChanges.removeValue(forKey: removed.id)
        if draft.translation?.defaultModel?.providerID == removed.id {
            draft.translation?.defaultModel = nil
        }
        selectedID = draft.aiProviders?.first?.id
    }

    private func addManualModel(index: Int) {
        let id = newModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        if draft.aiProviders?[index].models.contains(where: { $0.id == id }) == true {
            fetchStatusMessage = L10n.f("ai.validation.modelIDDuplicate", id)
            isFetchError = true
            return
        }
        draft.aiProviders?[index].models.append(AIModelConfig(id: id, displayName: nil, enabled: true))
        newModelID = ""
        if testModelID.isEmpty {
            testModelID = id
        }
        fetchStatusMessage = ""
    }

    private func resolvedDraftKey(for provider: AIProviderConfig) -> String? {
        if provider.auth == .none { return nil }
        let change = pendingKeyChanges[provider.id] ?? .unchanged
        switch change {
        case .replace(let newKey):
            return newKey
        case .remove:
            return nil
        case .unchanged:
            guard case .success(let normalized) = ProviderRegistry.normalizeBaseURL(provider.baseURL) else {
                return nil
            }
            return try? ProviderCredentialStore.readKey(providerID: provider.id, normalizedBaseURL: normalized)
        }
    }

    private func fetchModels(index: Int) {
        fetchTask?.cancel()
        let provider = providers[index]
        let targetID = provider.id
        let draftKey = resolvedDraftKey(for: provider)
        let client = OpenAICompatibleClient.ephemeralDraftClient(provider: provider, draftKey: draftKey)

        isFetchingModels = true
        fetchStatusMessage = ""
        isFetchError = false

        fetchTask = Task {
            do {
                let fetched = try await client.listModels(for: targetID)
                guard !Task.isCancelled, self.selectedID == targetID else { return }
                guard let currentIdx = self.draft.aiProviders?.firstIndex(where: { $0.id == targetID }) else { return }
                var existing = self.draft.aiProviders?[currentIdx].models ?? []
                let existingIDs = Set(existing.map(\.id))
                var added = 0
                for descriptor in fetched where !existingIDs.contains(descriptor.id) {
                    existing.append(AIModelConfig(id: descriptor.id, displayName: descriptor.displayName, enabled: false))
                    added += 1
                }
                self.draft.aiProviders?[currentIdx].models = existing
                self.fetchStatusMessage = L10n.f("ai.models.fetchDone", fetched.count, added)
                self.isFetchError = false
            } catch {
                guard !Task.isCancelled, self.selectedID == targetID else { return }
                self.fetchStatusMessage = error.localizedDescription
                self.isFetchError = true
            }
            if self.selectedID == targetID {
                self.isFetchingModels = false
            }
        }
    }

    private func runConnectionTest(index: Int) {
        let provider = providers[index]
        let targetID = provider.id
        let model = testModelID
        guard !model.isEmpty else { return }
        let draftKey = resolvedDraftKey(for: provider)
        let client = OpenAICompatibleClient.ephemeralDraftClient(provider: provider, draftKey: draftKey)

        isTesting = true
        testStatusMessage = ""
        isTestError = false
        let started = Date()

        Task {
            do {
                let req = ChatRequest(
                    providerID: targetID,
                    modelID: model,
                    messages: [
                        .system("Reply with OK."),
                        .user("ping"),
                    ],
                    stream: false
                )
                var received = ""
                for try await event in client.complete(req) {
                    if case .delta(let chunk) = event {
                        received += chunk
                    }
                }
                guard self.selectedID == targetID else { return }
                if received.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw AIClientError.emptyResponse
                }
                let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
                self.testStatusMessage = L10n.f("ai.test.success", elapsedMs)
                self.isTestError = false
            } catch {
                guard self.selectedID == targetID else { return }
                self.testStatusMessage = error.localizedDescription
                self.isTestError = true
            }
            if self.selectedID == targetID {
                self.isTesting = false
            }
        }
    }

    private func syncEditorTransientState() {
        keyInputText = ""
        guard let idx = selectedIndex else {
            testModelID = ""
            return
        }
        let provider = providers[idx]
        if case .replace(let value) = pendingKeyChanges[provider.id] {
            keyInputText = value
        }
        testModelID = provider.models.first(where: { $0.enabled })?.id ?? provider.models.first?.id ?? ""
    }
}
