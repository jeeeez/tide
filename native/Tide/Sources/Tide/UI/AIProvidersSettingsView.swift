import SwiftUI
import UniformTypeIdentifiers

private enum ModelFilterTab: String, CaseIterable, Identifiable {
    case all
    case enabled
    case disabled

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .all: return L10n.t("ai.models.tabAll")
        case .enabled: return L10n.t("ai.models.tabEnabled")
        case .disabled: return L10n.t("ai.models.tabDisabled")
        }
    }
}

private enum ModelTestState: Equatable {
    case testing
    case success(Int)
    case failure(String)
}

struct AIProvidersSettingsView: View {
    @Binding var draft: TideConfig
    @Binding var pendingKeyChanges: [UUID: CredentialDraftChange]
    let theme: TideTheme

    @State private var selectedID: UUID?
    @State private var showModelManager = false
    @State private var showDeleteConfirm = false
    @State private var keyInputText = ""
    @State private var isEditingKey = false
    @State private var cachedHasStoredKey = false
    @State private var modelTestStates: [String: ModelTestState] = [:]
    @State private var draggingModelID: String?
    @State private var dragOriginPos: Int?
    @State private var dragTargetPos: Int?
    @State private var dragTranslationY: CGFloat = 0
    @State private var measuredRowHeight: CGFloat = 46
    @State private var copiedModelID: String?
    @State private var copyToastTask: Task<Void, Never>?

    private var providers: [AIProviderConfig] {
        draft.aiProviders ?? []
    }

    private var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return providers.firstIndex(where: { $0.id == selectedID })
    }

    private var selectedBaseURL: String {
        guard let idx = selectedIndex else { return "" }
        return providers[idx].baseURL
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
            modelTestStates.removeAll()
            syncEditorTransientState()
        }
        .onChange(of: selectedBaseURL) { _ in
            refreshCachedStoredKey()
        }
        .onChange(of: pendingKeyChanges) { _ in
            refreshCachedStoredKey()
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
                        enabledModelsSection(index: idx)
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
                .sheet(isPresented: $showModelManager) {
                    ModelManagerSheet(
                        providerName: providers[idx].name.isEmpty ? providers[idx].preset.displayName : providers[idx].name,
                        initialModels: draft.aiProviders?[idx].models ?? [],
                        provider: providers[idx],
                        draftKey: resolvedDraftKey(for: providers[idx]),
                        theme: theme,
                        onSave: { updatedModels in
                            draft.aiProviders?[idx].models = updatedModels
                            showModelManager = false
                        },
                        onCancel: {
                            showModelManager = false
                        }
                    )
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
        HStack(spacing: 10) {
            StyledSwitch(
                isOn: Binding(
                    get: { draft.aiProviders?[index].enabled ?? true },
                    set: { draft.aiProviders?[index].enabled = $0 }
                ),
                theme: theme
            )
            Text(L10n.t("common.enabled"))
                .font(theme.font(size: 13, weight: .medium))
                .foregroundColor(theme.appText)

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

        return StyledField(label: L10n.t("ai.field.apiKey"), theme: theme) {
            VStack(alignment: .leading, spacing: 6) {
                if provider.auth == .none {
                    Text(L10n.t("ai.auth.noneHint"))
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.appMuted)
                } else {
                    HStack(spacing: 8) {
                        if cachedHasStoredKey && pending == .unchanged && !isEditingKey {
                            Button {
                                isEditingKey = true
                            } label: {
                                HStack(spacing: 8) {
                                    Text("••••••••••••••••••••••••")
                                        .font(.system(size: 13, design: .monospaced))
                                        .foregroundColor(theme.appText)
                                        .tracking(1.5)
                                    Spacer()
                                    Text(L10n.t("common.edit"))
                                        .font(theme.font(size: 11.5, weight: .medium))
                                        .foregroundColor(theme.accent)
                                }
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
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .pointerCursor()
                        } else {
                            SecureField(
                                cachedHasStoredKey && pending == .unchanged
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
                        }

                        if cachedHasStoredKey && pending == .unchanged && isEditingKey {
                            StyledButton(
                                title: L10n.t("common.cancel"),
                                variant: .secondary,
                                theme: theme,
                                height: 32
                            ) {
                                keyInputText = ""
                                isEditingKey = false
                            }
                        }

                        if cachedHasStoredKey || pending != .unchanged {
                            StyledIconButton(
                                systemImage: "trash",
                                theme: theme,
                                size: 34,
                                isDanger: true,
                                helpText: L10n.t("ai.key.remove")
                            ) {
                                keyInputText = ""
                                isEditingKey = false
                                pendingKeyChanges[provider.id] = .remove
                            }
                        }
                    }

                    Text(keyStatusHint(pending: pending, storedExists: cachedHasStoredKey))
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

    private func enabledModelsSection(index: Int) -> some View {
        let provider = providers[index]
        let enabledIndices = provider.models.indices.filter { provider.models[$0].enabled }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(L10n.t("ai.models.title")) (\(enabledIndices.count)/\(provider.models.count))")
                    .font(theme.font(size: 13, weight: .semibold))
                Spacer()
                StyledButton(
                    title: L10n.t("ai.models.manage"),
                    systemImage: "slider.horizontal.3",
                    variant: .primary,
                    theme: theme,
                    height: 28
                ) {
                    showModelManager = true
                }
            }

            Text(L10n.t("ai.models.costNote"))
                .font(theme.font(size: 10.5))
                .foregroundColor(theme.appMuted)

            VStack(spacing: 6) {
                if enabledIndices.isEmpty {
                    Text(L10n.t("ai.models.noEnabled"))
                        .font(theme.font(size: 12))
                        .foregroundColor(theme.appMuted)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity)
                } else {
                    let rowItems = enabledIndices.enumerated().map { (pos: $0.offset, modelIndex: $0.element, model: provider.models[$0.element]) }
                    ForEach(rowItems, id: \.model.id) { item in
                        enabledModelRow(
                            providerIndex: index,
                            modelIndex: item.modelIndex,
                            enabledPosition: item.pos,
                            enabledIndices: enabledIndices,
                            model: item.model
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

    private func enabledModelRow(
        providerIndex: Int,
        modelIndex: Int,
        enabledPosition: Int,
        enabledIndices: [Int],
        model: AIModelConfig
    ) -> some View {
        let testState = modelTestStates[model.id]
        let isTesting = (testState == .testing)
        let isDragging = (draggingModelID == model.id)
        let rowStep = measuredRowHeight + 6 // exact measured row height + VStack spacing

        let displacementY: CGFloat = {
            if isDragging { return dragTranslationY }
            guard let origin = dragOriginPos, let target = dragTargetPos, origin != target else { return 0 }
            if origin < target && enabledPosition > origin && enabledPosition <= target {
                return -rowStep
            }
            if origin > target && enabledPosition >= target && enabledPosition < origin {
                return rowStep
            }
            return 0
        }()

        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(isDragging ? theme.accent : theme.appMuted.opacity(0.8))
                .frame(width: 22, height: 30)
                .contentShape(Rectangle())
                .help(L10n.t("ai.models.dragToReorder"))
                .onHover { hovering in
                    guard draggingModelID == nil else { return }
                    if hovering {
                        NSCursor.openHand.set()
                    } else {
                        NSCursor.arrow.set()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged { value in
                            if draggingModelID == nil {
                                draggingModelID = model.id
                                dragOriginPos = enabledPosition
                                dragTargetPos = enabledPosition
                                NSCursor.closedHand.set()
                            }
                            guard draggingModelID == model.id, let origin = dragOriginPos else { return }
                            dragTranslationY = value.translation.height
                            let deltaSlots = Int((value.translation.height / rowStep).rounded())
                            let nextTarget = min(max(0, origin + deltaSlots), enabledIndices.count - 1)
                            if nextTarget != dragTargetPos {
                                withAnimation(.easeInOut(duration: 0.14)) {
                                    dragTargetPos = nextTarget
                                }
                            }
                        }
                        .onEnded { _ in
                            let origin = dragOriginPos
                            let target = dragTargetPos
                            let draggedID = draggingModelID
                            if let origin, let target, origin != target, let draggedID {
                                let targetID = providers[providerIndex].models[enabledIndices[target]].id
                                moveEnabledModel(providerIndex: providerIndex, fromID: draggedID, toID: targetID)
                            }
                            draggingModelID = nil
                            dragOriginPos = nil
                            dragTargetPos = nil
                            dragTranslationY = 0
                            NSCursor.arrow.set()
                        }
                )

            VStack(alignment: .leading, spacing: 2) {
                TextField(
                    model.id,
                    text: Binding(
                        get: { draft.aiProviders?[providerIndex].models[modelIndex].displayName ?? "" },
                        set: { draft.aiProviders?[providerIndex].models[modelIndex].displayName = $0 }
                    )
                )
                .textFieldStyle(.plain)
                .font(theme.font(size: 12.5, weight: .medium))

                Button {
                    AppController.shared.writeClipboardSilently(model.id)
                    copiedModelID = model.id
                    copyToastTask?.cancel()
                    copyToastTask = Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        guard !Task.isCancelled else { return }
                        if copiedModelID == model.id {
                            copiedModelID = nil
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(model.id)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(copiedModelID == model.id ? theme.accent : theme.appMuted)
                            .lineLimit(1)
                        if copiedModelID == model.id {
                            Text(L10n.t("translation.copied"))
                                .font(theme.font(size: 10, weight: .medium))
                                .foregroundColor(theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("action.copy"))
                .pointerCursor()
            }

            Spacer(minLength: 8)

            modelTestBadge(state: testState)

            StyledButton(
                title: L10n.t("ai.models.test"),
                systemImage: "bolt.horizontal",
                variant: .secondary,
                theme: theme,
                height: 26,
                isDisabled: isTesting
            ) {
                runModelTest(providerIndex: providerIndex, modelID: model.id)
            }

            Button {
                modelTestStates.removeValue(forKey: model.id)
                draft.aiProviders?[providerIndex].models[modelIndex].enabled = false
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundColor(theme.appMuted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(L10n.t("ai.models.disable"))
            .pointerCursor()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isDragging ? theme.appSurface : theme.appControl.opacity(0.65))
                    .onAppear {
                        if geo.size.height > 20 {
                            measuredRowHeight = geo.size.height
                        }
                    }
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isDragging ? theme.accent.opacity(0.8) : Color.clear, lineWidth: 1)
        )
        .shadow(color: isDragging ? Color.black.opacity(0.22) : .clear, radius: isDragging ? 8 : 0, x: 0, y: isDragging ? 3 : 0)
        .offset(y: displacementY)
        .zIndex(isDragging ? 10 : 0)
    }

    @ViewBuilder
    private func modelTestBadge(state: ModelTestState?) -> some View {
        switch state {
        case .testing:
            ProgressView()
                .controlSize(.small)
        case .success(let elapsedMs):
            Text("✓ \(elapsedMs) ms")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundColor(theme.accent)
        case .failure(let msg):
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundColor(theme.danger)
                .help(msg)
        case nil:
            EmptyView()
        }
    }

    // MARK: - Actions

    private func moveEnabledModel(providerIndex: Int, fromID: String, toID: String) {
        guard fromID != toID,
              var list = draft.aiProviders?[providerIndex].models,
              let fromIdx = list.firstIndex(where: { $0.id == fromID }),
              let toIdx = list.firstIndex(where: { $0.id == toID })
        else { return }
        let moved = list.remove(at: fromIdx)
        list.insert(moved, at: toIdx)
        draft.aiProviders?[providerIndex].models = list
    }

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

    private func runModelTest(providerIndex: Int, modelID: String) {
        let provider = providers[providerIndex]
        let targetID = provider.id
        let draftKey = resolvedDraftKey(for: provider)
        let client = OpenAICompatibleClient.ephemeralDraftClient(provider: provider, draftKey: draftKey)

        modelTestStates[modelID] = .testing
        let started = Date()

        Task {
            do {
                let req = ChatRequest(
                    providerID: targetID,
                    modelID: modelID,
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
                self.modelTestStates[modelID] = .success(elapsedMs)
            } catch {
                guard self.selectedID == targetID else { return }
                self.modelTestStates[modelID] = .failure(error.localizedDescription)
            }
        }
    }

    private func syncEditorTransientState() {
        keyInputText = ""
        isEditingKey = false
        guard let idx = selectedIndex else {
            cachedHasStoredKey = false
            return
        }
        let provider = providers[idx]
        if case .replace(let value) = pendingKeyChanges[provider.id] {
            keyInputText = value
        }
        refreshCachedStoredKey()
    }

    private func refreshCachedStoredKey() {
        guard let idx = selectedIndex else {
            cachedHasStoredKey = false
            return
        }
        let provider = providers[idx]
        guard case .success(let normalized) = ProviderRegistry.normalizeBaseURL(provider.baseURL) else {
            cachedHasStoredKey = false
            return
        }
        cachedHasStoredKey = ProviderCredentialStore.hasKey(providerID: provider.id, normalizedBaseURL: normalized)
    }
}

// MARK: - Model Manager Sheet

private struct ModelManagerSheet: View {
    let providerName: String
    let initialModels: [AIModelConfig]
    let provider: AIProviderConfig
    let draftKey: String?
    let theme: TideTheme
    let onSave: ([AIModelConfig]) -> Void
    let onCancel: () -> Void

    @State private var workingModels: [AIModelConfig] = []
    @State private var newModelID = ""
    @State private var searchText = ""
    @State private var activeTab: ModelFilterTab = .all
    /// Frozen set of model IDs visible in the current tab so toggling doesn't make rows vanish immediately.
    @State private var tabSnapshotIDs: Set<String> = []
    @State private var isFetching = false
    @State private var fetchTask: Task<Void, Never>?
    @State private var fetchStatusMessage = ""
    @State private var isFetchError = false
    @State private var copiedModelID: String?
    @State private var copyToastTask: Task<Void, Never>?
    @State private var modelTestStates: [String: ModelTestState] = [:]
    @State private var isTestingAll = false
    @State private var testAllTask: Task<Void, Never>?
    @State private var showTestAllConfirm = false

    private var enabledCount: Int {
        workingModels.filter(\.enabled).count
    }

    private var disabledCount: Int {
        workingModels.count - enabledCount
    }

    private var filteredSortedIndices: [Int] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = workingModels.indices.filter { idx in
            let model = workingModels[idx]
            if activeTab != .all && !tabSnapshotIDs.contains(model.id) {
                return false
            }
            guard !query.isEmpty else { return true }
            return model.resolvedDisplayName.lowercased().contains(query) ||
                model.id.lowercased().contains(query)
        }
        // Sort alphabetically by display name (case-insensitive natural order).
        return matched.sorted { left, right in
            let lName = workingModels[left].resolvedDisplayName
            let rName = workingModels[right].resolvedDisplayName
            let cmp = lName.localizedStandardCompare(rName)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return workingModels[left].id.localizedStandardCompare(workingModels[right].id) == .orderedAscending
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("\(L10n.t("ai.models.manageTitle")) · \(providerName)")
                    .font(theme.font(size: 15, weight: .semibold))
                Spacer()
                if isTestingAll {
                    StyledButton(
                        title: L10n.t("translation.stop"),
                        systemImage: "stop.fill",
                        variant: .secondary,
                        theme: theme,
                        height: 28,
                        action: stopTestAll
                    )
                } else {
                    StyledButton(
                        title: L10n.t("ai.models.testAll"),
                        systemImage: "bolt.horizontal",
                        variant: .secondary,
                        theme: theme,
                        height: 28,
                        isDisabled: filteredSortedIndices.isEmpty
                    ) {
                        if filteredSortedIndices.count > 10 {
                            showTestAllConfirm = true
                        } else {
                            startTestAll()
                        }
                    }
                }
                StyledButton(
                    title: isFetching ? L10n.t("common.loading") : L10n.t("ai.models.fetch"),
                    systemImage: "arrow.triangle.2.circlepath",
                    variant: .secondary,
                    theme: theme,
                    height: 28,
                    isDisabled: isFetching,
                    action: fetchModels
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            if !fetchStatusMessage.isEmpty {
                HStack {
                    Text(fetchStatusMessage)
                        .font(theme.font(size: 11.5))
                        .foregroundColor(isFetchError ? theme.danger : theme.appMuted)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
            }

            VStack(spacing: 10) {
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
                        height: 30,
                        action: addManualModel
                    )
                }

                StyledTextField(
                    placeholder: L10n.t("ai.models.searchPlaceholder"),
                    text: $searchText,
                    theme: theme,
                    height: 32
                )

                HStack(spacing: 8) {
                    tabButton(.all, count: workingModels.count)
                    tabButton(.enabled, count: enabledCount)
                    tabButton(.disabled, count: disabledCount)
                    Spacer()
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)

            Rectangle().fill(theme.appBorder).frame(height: 1)

            let indices = filteredSortedIndices
            if indices.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20))
                        .foregroundColor(theme.appMuted.opacity(0.6))
                    Text(L10n.t("ai.models.empty"))
                        .font(theme.font(size: 12.5))
                        .foregroundColor(theme.appMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(indices, id: \.self) { idx in
                            let model = workingModels[idx]
                            HStack(spacing: 10) {
                                Button {
                                    workingModels[idx].enabled.toggle()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: model.enabled ? "checkmark.square.fill" : "square")
                                            .font(.system(size: 14))
                                            .foregroundColor(model.enabled ? theme.accent : theme.appMuted)
                                        Text(model.resolvedDisplayName)
                                            .font(theme.font(size: 12.5, weight: model.enabled ? .medium : .regular))
                                            .foregroundColor(theme.appText)
                                            .lineLimit(1)
                                        Spacer(minLength: 8)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(model.resolvedDisplayName)

                                Button {
                                    AppController.shared.writeClipboardSilently(model.id)
                                    copiedModelID = model.id
                                    copyToastTask?.cancel()
                                    copyToastTask = Task {
                                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                                        guard !Task.isCancelled else { return }
                                        if copiedModelID == model.id {
                                            copiedModelID = nil
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        if copiedModelID == model.id {
                                            Text(L10n.t("translation.copied"))
                                                .font(theme.font(size: 10, weight: .medium))
                                                .foregroundColor(theme.accent)
                                        }
                                        Text(model.id)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(copiedModelID == model.id ? theme.accent : theme.appMuted)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("\(L10n.t("action.copy")): \(model.id)")

                                modelTestStatusView(modelID: model.id)

                                Button {
                                    runModelTest(modelID: model.id)
                                } label: {
                                    Image(systemName: "bolt.horizontal")
                                        .font(.system(size: 11))
                                        .foregroundColor(modelTestStates[model.id] == .testing ? theme.appMuted.opacity(0.35) : theme.appMuted)
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .disabled(modelTestStates[model.id] == .testing)
                                .help(L10n.t("ai.models.test"))

                                Button {
                                    modelTestStates.removeValue(forKey: model.id)
                                    tabSnapshotIDs.remove(model.id)
                                    workingModels.remove(at: idx)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundColor(theme.appMuted.opacity(0.75))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .help(L10n.t("common.delete"))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(model.enabled ? theme.accent.opacity(0.08) : Color.clear)
                            )
                        }
                    }
                    .padding(10)
                }
            }

            Rectangle().fill(theme.appBorder).frame(height: 1)

            HStack(spacing: 10) {
                Text("\(enabledCount) / \(workingModels.count)")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundColor(theme.appMuted)
                Spacer()
                StyledButton(
                    title: L10n.t("common.cancel"),
                    variant: .secondary,
                    theme: theme,
                    height: 30
                ) {
                    fetchTask?.cancel()
                    onCancel()
                }
                StyledButton(
                    title: L10n.t("ai.models.done"),
                    variant: .primary,
                    theme: theme,
                    height: 30
                ) {
                    fetchTask?.cancel()
                    onSave(workingModels)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 660, height: 500)
        .foregroundColor(theme.appText)
        .background(theme.appSurface)
        .onAppear {
            workingModels = initialModels
            rebuildTabSnapshot(for: activeTab)
        }
        .onDisappear {
            fetchTask?.cancel()
            stopTestAll()
        }
        .onExitCommand {
            fetchTask?.cancel()
            stopTestAll()
            onCancel()
        }
        .alert(L10n.t("ai.models.testAllConfirmTitle"), isPresented: $showTestAllConfirm) {
            Button(L10n.t("common.cancel"), role: .cancel) {}
            Button(L10n.t("ai.models.testAll")) {
                startTestAll()
            }
        } message: {
            Text(L10n.f("ai.models.testAllConfirmMessage", filteredSortedIndices.count))
        }
    }

    private func tabButton(_ tab: ModelFilterTab, count: Int) -> some View {
        let isSelected = activeTab == tab
        return Button {
            activeTab = tab
            rebuildTabSnapshot(for: tab)
        } label: {
            Text("\(tab.localizedTitle) (\(count))")
                .font(theme.font(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundColor(isSelected ? theme.appNavActiveText : theme.appMuted)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? theme.appNavActive : theme.appControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? theme.accent.opacity(0.5) : theme.appBorder, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func rebuildTabSnapshot(for tab: ModelFilterTab) {
        switch tab {
        case .all:
            tabSnapshotIDs = Set(workingModels.map(\.id))
        case .enabled:
            tabSnapshotIDs = Set(workingModels.filter(\.enabled).map(\.id))
        case .disabled:
            tabSnapshotIDs = Set(workingModels.filter { !$0.enabled }.map(\.id))
        }
    }

    private func addManualModel() {
        let id = newModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        if workingModels.contains(where: { $0.id == id }) {
            fetchStatusMessage = L10n.f("ai.validation.modelIDDuplicate", id)
            isFetchError = true
            return
        }
        workingModels.append(AIModelConfig(id: id, displayName: nil, enabled: true))
        if activeTab == .enabled || activeTab == .all {
            tabSnapshotIDs.insert(id)
        }
        newModelID = ""
        fetchStatusMessage = ""
        isFetchError = false
    }

    private func fetchModels() {
        fetchTask?.cancel()
        let client = OpenAICompatibleClient.ephemeralDraftClient(provider: provider, draftKey: draftKey)
        let targetID = provider.id

        isFetching = true
        fetchStatusMessage = ""
        isFetchError = false

        fetchTask = Task {
            do {
                let fetched = try await client.listModels(for: targetID)
                guard !Task.isCancelled else { return }
                let existingIDs = Set(self.workingModels.map(\.id))
                var added = 0
                for descriptor in fetched where !existingIDs.contains(descriptor.id) {
                    self.workingModels.append(AIModelConfig(id: descriptor.id, displayName: descriptor.displayName, enabled: false))
                    if self.activeTab == .disabled || self.activeTab == .all {
                        self.tabSnapshotIDs.insert(descriptor.id)
                    }
                    added += 1
                }
                self.fetchStatusMessage = L10n.f("ai.models.fetchDone", fetched.count, added)
                self.isFetchError = false
            } catch {
                guard !Task.isCancelled else { return }
                self.fetchStatusMessage = error.localizedDescription
                self.isFetchError = true
            }
            self.isFetching = false
        }
    }

    @ViewBuilder
    private func modelTestStatusView(modelID: String) -> some View {
        switch modelTestStates[modelID] {
        case .testing:
            ProgressView()
                .controlSize(.small)
        case .success(let elapsedMs):
            Text("✓ \(elapsedMs) ms")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundColor(theme.accent)
        case .failure(let msg):
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundColor(theme.danger)
                .help(msg)
        case nil:
            EmptyView()
        }
    }

    private func runModelTest(modelID: String) {
        let client = OpenAICompatibleClient.ephemeralDraftClient(provider: provider, draftKey: draftKey)
        let targetID = provider.id
        modelTestStates[modelID] = .testing

        Task {
            let result = await Self.executePing(client: client, providerID: targetID, modelID: modelID)
            self.modelTestStates[modelID] = result
        }
    }

    private func startTestAll() {
        stopTestAll()
        let ids = filteredSortedIndices.map { workingModels[$0].id }
        guard !ids.isEmpty else { return }
        let client = OpenAICompatibleClient.ephemeralDraftClient(provider: provider, draftKey: draftKey)
        let targetID = provider.id
        isTestingAll = true

        testAllTask = Task {
            let maxConcurrency = 4
            var iterator = ids.makeIterator()
            await withTaskGroup(of: (String, ModelTestState).self) { group in
                func enqueueNext() {
                    guard !Task.isCancelled, let nextID = iterator.next() else { return }
                    modelTestStates[nextID] = .testing
                    group.addTask {
                        let state = await Self.executePing(client: client, providerID: targetID, modelID: nextID)
                        return (nextID, state)
                    }
                }
                for _ in 0..<min(maxConcurrency, ids.count) {
                    enqueueNext()
                }
                for await (id, state) in group {
                    if !Task.isCancelled {
                        modelTestStates[id] = state
                        enqueueNext()
                    }
                }
            }
            if !Task.isCancelled {
                isTestingAll = false
                testAllTask = nil
            }
        }
    }

    private func stopTestAll() {
        testAllTask?.cancel()
        testAllTask = nil
        isTestingAll = false
        for (id, state) in modelTestStates where state == .testing {
            modelTestStates.removeValue(forKey: id)
        }
    }

    private static func executePing(
        client: OpenAICompatibleClient,
        providerID: UUID,
        modelID: String
    ) async -> ModelTestState {
        let started = Date()
        do {
            let req = ChatRequest(
                providerID: providerID,
                modelID: modelID,
                messages: [
                    .system("Reply with OK."),
                    .user("ping"),
                ],
                stream: false
            )
            var received = ""
            for try await event in client.complete(req) {
                if Task.isCancelled {
                    return .failure(L10n.t("translation.status.stopped"))
                }
                if case .delta(let chunk) = event {
                    received += chunk
                }
            }
            if received.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw AIClientError.emptyResponse
            }
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
            return .success(elapsedMs)
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}
