import AppKit
import Combine
import Foundation

enum TranslationStatus: Equatable {
    case idle
    case ready
    case debouncing
    case requesting
    case streaming
    case completed
    case stopped
    case failed(String)
    case blocked(String)

    var isBusy: Bool {
        self == .requesting || self == .streaming
    }
}

enum DictionaryUIState: Equatable {
    case idle
    case loading
    case loaded(DictionaryEntry)
    case failed
}

struct PendingConsentPrompt: Identifiable, Equatable {
    let id = UUID()
    let providerID: UUID
    let providerName: String
    let host: String
    let normalizedBaseURL: String
    let modelLabel: String
}

private final class ProviderSnapshotBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [AIProviderConfig] = []

    func update(_ next: [AIProviderConfig]) {
        lock.lock()
        items = next
        lock.unlock()
    }

    func read() -> [AIProviderConfig] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

@MainActor
final class TranslationViewModel: ObservableObject {
    @Published var sourceText = ""
    @Published var translatedText = ""
    @Published var selectedSource: String = TranslationLanguage.autoCode
    @Published var selectedTarget: String = TranslationLanguage.zhHans.rawValue
    @Published var detectedSource: TranslationLanguage?
    @Published var isTargetManuallyPinned = false
    @Published var selectedModel: ModelRef?
    @Published var availableModels: [ResolvedModelOption] = []
    @Published var status: TranslationStatus = .idle
    @Published var dictionaryState: DictionaryUIState = .idle
    @Published var historyItems: [TranslationHistoryItem] = []
    @Published var isHistoryCorrupted = false
    @Published var isHistoryVisible = false
    @Published var bannerMessage: String?
    @Published var showAccessibilityButton = false
    @Published var showNonStreamingRetry = false
    @Published var copiedToast = false
    @Published var pendingConsent: PendingConsentPrompt?
    @Published var showHistoryOnboarding = false
    @Published var focusToken = 0
    @Published var lastCompletedHistoryID: UUID?
    @Published var isHistoryNoticeUnavailableModel = false

    private unowned let controller: AppController
    private let providerSnapshot = ProviderSnapshotBox()
    private let aiClient: OpenAICompatibleClient
    private let translationService: TranslationService
    private let dictionaryService: DictionaryService

    private var activeRequestID = UUID()
    private var debounceTask: Task<Void, Never>?
    private var translateTask: Task<Void, Never>?
    private var dictionaryTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var pendingStreamBuffer = ""
    private var isComposingIME = false
    private var activeConfigSignature = ""
    private var lastCompletedSnapshot: (source: String, target: String, text: String, model: ModelRef)?
    private var lastToastTask: Task<Void, Never>?

    init(controller: AppController) {
        self.controller = controller
        let box = self.providerSnapshot
        box.update(controller.config.aiProviders ?? [])
        let client = OpenAICompatibleClient(
            providers: {
                box.read()
            }
        )
        self.aiClient = client
        self.translationService = TranslationService(client: client)
        self.dictionaryService = DictionaryService(client: client)

        refreshFromConfig(initial: true)
        loadHistory()
    }

    var translationConfig: TranslationConfig {
        controller.config.translation ?? TranslationConfig()
    }

    var providers: [AIProviderConfig] {
        controller.config.aiProviders ?? []
    }

    var selectedModelOption: ResolvedModelOption? {
        guard let selectedModel else { return nil }
        return availableModels.first(where: { $0.ref == selectedModel })
    }

    var canSwap: Bool {
        guard status == .completed else { return false }
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        let actualSource = selectedSource == TranslationLanguage.autoCode ? detectedSource?.rawValue : selectedSource
        guard let src = actualSource, !src.isEmpty else { return false }
        return src != selectedTarget
    }

    var statusLabel: String {
        switch status {
        case .idle:
            return availableModels.isEmpty ? L10n.t("translation.noModelShort") : ""
        case .ready:
            return L10n.t("translation.status.ready")
        case .debouncing:
            return L10n.t("translation.status.waiting")
        case .requesting:
            return L10n.t("translation.status.translating")
        case .streaming:
            return L10n.t("translation.status.streaming")
        case .completed:
            return L10n.t("translation.status.completed")
        case .stopped:
            return L10n.t("translation.status.stopped")
        case .failed(let msg):
            return msg
        case .blocked(let msg):
            return msg
        }
    }

    var characterCount: Int {
        sourceText.count
    }

    var isOverCharacterLimit: Bool {
        sourceText.count > TranslationConfig.maxInputCharacters
    }

    func isModelAvailable(_ ref: ModelRef) -> Bool {
        availableModels.contains(where: { $0.ref == ref })
    }

    // MARK: - Config Sync

    func refreshFromConfig(initial: Bool = false) {
        providerSnapshot.update(providers)
        let cfg = translationConfig
        let nextAvailable = ProviderRegistry.enabledModels(in: providers)
        let signature = providers.map { "\($0.id)|\($0.enabled)|\($0.baseURL)|\($0.auth.rawValue)|\($0.rawAPIType ?? "")" }.joined(separator: ";")
        let connectionChanged = !initial && signature != activeConfigSignature
        activeConfigSignature = signature
        availableModels = nextAvailable

        if initial {
            selectedTarget = cfg.effectivePrimaryTarget.rawValue
            selectedModel = ProviderRegistry.resolveInitialModel(providers: providers, translation: cfg)
            if !LastModelStore.hasDecidedHistory && !cfg.effectiveHistoryEnabled {
                showHistoryOnboarding = true
            }
            return
        }

        // If current model was removed/disabled or provider connection changed, cancel affected requests safely.
        if let current = selectedModel, !nextAvailable.contains(where: { $0.ref == current }) {
            cancelActiveWork()
            selectedModel = ProviderRegistry.resolveInitialModel(providers: providers, translation: cfg)
            isHistoryNoticeUnavailableModel = false
            if !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                status = selectedModel == nil
                    ? .blocked(L10n.t("translation.noModelShort"))
                    : .ready
            }
        } else if selectedModel == nil {
            selectedModel = ProviderRegistry.resolveInitialModel(providers: providers, translation: cfg)
            if selectedModel != nil && !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                status = .ready
            }
        } else if connectionChanged && status.isBusy {
            cancelActiveWork()
            status = .stopped
        }

        if !cfg.effectiveHistoryEnabled {
            showHistoryOnboarding = LastModelStore.hasDecidedHistory ? false : showHistoryOnboarding
        } else {
            showHistoryOnboarding = false
        }
    }

    // MARK: - Entry Points

    func applyIncomingText(_ text: String, fromSelection: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Avoid re-billing when hotkey is pressed repeatedly on the exact same text & active/completed request.
        if fromSelection && sourceText == text && (status.isBusy || status == .completed) {
            focusInput()
            return
        }

        bannerMessage = nil
        showAccessibilityButton = false
        isHistoryNoticeUnavailableModel = false
        cancelActiveWork()
        sourceText = text
        translatedText = ""
        dictionaryState = .idle
        lastCompletedHistoryID = nil
        lastCompletedSnapshot = nil
        updateDetectionAndAutoTarget(for: text)
        focusInput()

        if translationConfig.effectiveAutoTranslate {
            startTranslation(forceNonStream: false)
        } else {
            status = .ready
        }
    }

    func handleSelectionReadFailure(_ result: SelectionReadResult) {
        showAccessibilityButton = false
        switch result {
        case .selfApp, .stale:
            return
        case .permissionDenied:
            bannerMessage = L10n.t("translation.ax.permissionDenied")
            showAccessibilityButton = true
        case .empty:
            bannerMessage = L10n.t("translation.ax.empty")
        case .secureField:
            bannerMessage = L10n.t("translation.ax.secureField")
        case .timeout, .unavailable:
            bannerMessage = L10n.t("translation.ax.unavailable")
            showAccessibilityButton = true
        case .text:
            break
        }
    }

    func focusInput() {
        focusToken += 1
    }

    // MARK: - User Actions

    func handleComposingChange(_ composing: Bool) {
        isComposingIME = composing
        if composing {
            debounceTask?.cancel()
            debounceTask = nil
        }
    }

    func handleSourceChanged() {
        guard !isComposingIME else { return }
        bannerMessage = nil
        showAccessibilityButton = false
        showNonStreamingRetry = false
        isHistoryNoticeUnavailableModel = false
        cancelActiveWork()
        translatedText = ""
        dictionaryState = .idle
        lastCompletedHistoryID = nil
        lastCompletedSnapshot = nil

        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            detectedSource = nil
            status = .idle
            return
        }

        if isOverCharacterLimit {
            status = .failed(L10n.f("translation.error.tooLong", TranslationConfig.maxInputCharacters))
            return
        }

        updateDetectionAndAutoTarget(for: sourceText)

        guard selectedModel != nil else {
            status = .blocked(L10n.t("translation.noModelShort"))
            return
        }

        guard translationConfig.effectiveAutoTranslate else {
            status = .ready
            return
        }

        status = .debouncing
        let delayMs = translationConfig.effectiveDebounceMs
        let capturedID = activeRequestID
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
            guard !Task.isCancelled, let self, self.activeRequestID == capturedID else { return }
            self.startTranslation(forceNonStream: false)
        }
    }

    func selectSource(_ code: String) {
        guard selectedSource != code else { return }
        selectedSource = code
        if code == TranslationLanguage.autoCode {
            updateDetectionAndAutoTarget(for: sourceText)
        }
        retranslateIfNeeded()
    }

    func selectTarget(_ code: String) {
        guard selectedTarget != code else { return }
        selectedTarget = code
        isTargetManuallyPinned = true
        retranslateIfNeeded()
    }

    func restoreAutoTarget() {
        isTargetManuallyPinned = false
        updateDetectionAndAutoTarget(for: sourceText)
        retranslateIfNeeded()
    }

    func selectModel(_ ref: ModelRef) {
        guard selectedModel != ref else { return }
        selectedModel = ref
        isHistoryNoticeUnavailableModel = false
        if translationConfig.effectiveRememberLastModel {
            LastModelStore.save(ref)
        }
        retranslateIfNeeded()
    }

    func swapLanguagesAndText() {
        guard canSwap else { return }
        let actualSource = selectedSource == TranslationLanguage.autoCode ? detectedSource?.rawValue : selectedSource
        guard let newTarget = actualSource else { return }
        let newSource = selectedTarget
        let oldTranslation = translatedText
        let oldSource = sourceText

        cancelActiveWork()
        selectedSource = newSource
        selectedTarget = newTarget
        isTargetManuallyPinned = true
        detectedSource = TranslationLanguage(rawValue: newSource)
        sourceText = oldTranslation
        translatedText = oldSource
        dictionaryState = .idle
        lastCompletedHistoryID = nil
        lastCompletedSnapshot = nil
        status = .ready
        focusInput()
    }

    func clearAll() {
        cancelActiveWork()
        sourceText = ""
        translatedText = ""
        detectedSource = nil
        dictionaryState = .idle
        bannerMessage = nil
        showAccessibilityButton = false
        showNonStreamingRetry = false
        isHistoryNoticeUnavailableModel = false
        lastCompletedHistoryID = nil
        lastCompletedSnapshot = nil
        status = .idle
        focusInput()
    }

    func stopCurrentWork() {
        guard status.isBusy || status == .debouncing else { return }
        let hadPartial = !translatedText.isEmpty || !pendingStreamBuffer.isEmpty
        flushPendingStreamText()
        cancelActiveWork()
        status = hadPartial ? .stopped : .ready
    }

    func triggerTranslateNow(forceNonStream: Bool = false) {
        showNonStreamingRetry = false
        startTranslation(forceNonStream: forceNonStream)
    }

    func retryDictionaryOnly() {
        guard let snap = lastCompletedSnapshot,
              translationConfig.effectiveDictionaryEnabled,
              DictionaryService.isEnglishWordCandidate(snap.text, explicitSource: snap.source)
        else { return }
        startDictionaryLookup(
            word: snap.text,
            targetLanguage: snap.target,
            model: snap.model,
            requestID: activeRequestID,
            historyItemID: lastCompletedHistoryID
        )
    }

    func copyTranslation() {
        guard !translatedText.isEmpty else { return }
        controller.writeClipboardSilently(translatedText)
        copiedToast = true
        lastToastTask?.cancel()
        lastToastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.copiedToast = false
        }
    }

    func confirmPendingConsent() {
        guard let prompt = pendingConsent else { return }
        ProviderAuthConsentStore.authorize(providerID: prompt.providerID, normalizedBaseURL: prompt.normalizedBaseURL)
        pendingConsent = nil
        startTranslation(forceNonStream: false)
    }

    func declinePendingConsent() {
        pendingConsent = nil
        status = .ready
    }

    func decideHistoryOnboarding(enable: Bool) {
        LastModelStore.hasDecidedHistory = true
        showHistoryOnboarding = false
        if enable {
            var next = controller.config
            var tCfg = next.translation ?? TranslationConfig()
            tCfg.historyEnabled = true
            next.translation = tCfg
            try? controller.saveConfig(next)
        }
    }

    func handleWindowClose() {
        cancelActiveWork()
        sourceText = ""
        translatedText = ""
        dictionaryState = .idle
        bannerMessage = nil
        pendingConsent = nil
        lastCompletedSnapshot = nil
        lastCompletedHistoryID = nil
        status = .idle
    }

    // MARK: - History

    func loadHistory() {
        Task {
            let result = await TranslationHistoryStore.shared.loadAll()
            self.historyItems = result.items
            self.isHistoryCorrupted = result.corrupted
        }
    }

    func restoreHistoryItem(_ item: TranslationHistoryItem) {
        cancelActiveWork()
        sourceText = item.sourceText
        translatedText = item.translatedText
        selectedSource = item.sourceLanguage
        detectedSource = item.detectedLanguage.flatMap(TranslationLanguage.init(rawValue:))
        selectedTarget = item.targetLanguage
        isTargetManuallyPinned = true
        if isModelAvailable(item.modelRef) {
            selectedModel = item.modelRef
            isHistoryNoticeUnavailableModel = false
        } else {
            isHistoryNoticeUnavailableModel = true
        }
        if let dict = item.dictionary {
            dictionaryState = .loaded(dict)
        } else {
            dictionaryState = .idle
        }
        lastCompletedHistoryID = item.id
        lastCompletedSnapshot = (
            source: item.sourceLanguage,
            target: item.targetLanguage,
            text: item.sourceText,
            model: item.modelRef
        )
        bannerMessage = nil
        showAccessibilityButton = false
        showNonStreamingRetry = false
        status = .completed
    }

    func deleteHistoryItem(_ item: TranslationHistoryItem) {
        Task {
            do {
                try await TranslationHistoryStore.shared.delete(id: item.id)
                let result = await TranslationHistoryStore.shared.loadAll()
                self.historyItems = result.items
                if self.lastCompletedHistoryID == item.id {
                    self.lastCompletedHistoryID = nil
                }
            } catch {
                self.bannerMessage = L10n.t("history.saveFailed")
            }
        }
    }

    func clearHistory() {
        Task {
            do {
                try await TranslationHistoryStore.shared.clearAll()
                self.historyItems = []
                self.isHistoryCorrupted = false
                self.lastCompletedHistoryID = nil
            } catch {
                self.bannerMessage = L10n.t("history.saveFailed")
            }
        }
    }

    // MARK: - Internal Execution

    private func updateDetectionAndAutoTarget(for text: String) {
        guard selectedSource == TranslationLanguage.autoCode else {
            detectedSource = TranslationLanguage(rawValue: selectedSource)
            return
        }
        let detected = LanguageResolver.detectLanguage(for: text)
        detectedSource = detected
        if !isTargetManuallyPinned {
            let cfg = translationConfig
            let resolved = LanguageResolver.resolveAutoTarget(
                detectedSource: detected,
                primary: cfg.effectivePrimaryTarget,
                secondary: cfg.effectiveSecondaryTarget
            )
            selectedTarget = resolved.rawValue
        }
    }

    private func retranslateIfNeeded() {
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        cancelActiveWork()
        translatedText = ""
        dictionaryState = .idle
        if translationConfig.effectiveAutoTranslate {
            startTranslation(forceNonStream: false)
        } else {
            status = .ready
        }
    }

    private func cancelActiveWork() {
        activeRequestID = UUID()
        debounceTask?.cancel()
        debounceTask = nil
        translateTask?.cancel()
        translateTask = nil
        dictionaryTask?.cancel()
        dictionaryTask = nil
        flushTask?.cancel()
        flushTask = nil
        pendingStreamBuffer = ""
    }

    private func startTranslation(forceNonStream: Bool) {
        let text = sourceText
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            status = .idle
            return
        }
        guard !isOverCharacterLimit else {
            status = .failed(L10n.f("translation.error.tooLong", TranslationConfig.maxInputCharacters))
            return
        }
        guard let modelRef = selectedModel,
              let provider = ProviderRegistry.resolveProvider(id: modelRef.providerID, in: providers),
              provider.enabled
        else {
            status = .blocked(L10n.t("translation.noModelShort"))
            return
        }

        if selectedSource != TranslationLanguage.autoCode && selectedSource == selectedTarget {
            status = .blocked(L10n.t("translation.error.sameLanguage"))
            return
        }

        guard case .success(let normalizedURL) = ProviderRegistry.normalizeBaseURL(provider.baseURL) else {
            status = .failed(L10n.t("ai.error.invalidBaseURL"))
            return
        }

        if !ProviderAuthConsentStore.isAuthorized(providerID: provider.id, normalizedBaseURL: normalizedURL) {
            let modelLabel = selectedModelOption?.label ?? "\(provider.name) / \(modelRef.modelID)"
            pendingConsent = PendingConsentPrompt(
                providerID: provider.id,
                providerName: provider.name,
                host: ProviderRegistry.hostDisplay(for: normalizedURL),
                normalizedBaseURL: normalizedURL,
                modelLabel: modelLabel
            )
            status = .blocked(L10n.t("translation.consent.waiting"))
            return
        }

        cancelActiveWork()
        let requestID = activeRequestID
        let sourceCode = selectedSource
        let detectedSnapshot = detectedSource?.rawValue
        let targetCode = selectedTarget
        let useStream = forceNonStream ? false : translationConfig.effectiveStream
        let style = translationConfig.effectiveStyleInstruction
        let providerName = provider.name
        let modelName = selectedModelOption?.modelDisplayName ?? modelRef.modelID
        let shouldLookupDictionary = translationConfig.effectiveDictionaryEnabled &&
            DictionaryService.isEnglishWordCandidate(trimmed, explicitSource: sourceCode)
        let shouldSaveHistory = translationConfig.effectiveHistoryEnabled
        let historyLimit = translationConfig.effectiveHistoryLimit

        translatedText = ""
        dictionaryState = .idle
        showNonStreamingRetry = false
        status = .requesting

        let request = TranslationRequest(
            id: requestID,
            text: text,
            source: sourceCode,
            target: targetCode,
            model: modelRef,
            stream: useStream,
            styleInstruction: style
        )

        translateTask = Task { [weak self] in
            guard let self else { return }
            let historyGen = await TranslationHistoryStore.shared.currentGeneration()
            var accumulated = ""

            do {
                for try await event in self.translationService.translate(request) {
                    guard !Task.isCancelled, self.activeRequestID == requestID else { return }
                    switch event {
                    case .delta(let chunk):
                        accumulated += chunk
                        self.enqueueStreamChunk(chunk, requestID: requestID)
                        if self.status != .streaming {
                            self.status = .streaming
                        }
                    case .completed:
                        self.flushPendingStreamText()
                    }
                }
                guard !Task.isCancelled, self.activeRequestID == requestID else { return }
                self.flushPendingStreamText()
                let finalText = accumulated.isEmpty ? self.translatedText : accumulated
                guard !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self.status = .failed(L10n.t("ai.error.emptyResponse"))
                    return
                }
                self.translatedText = finalText
                self.status = .completed
                self.lastCompletedSnapshot = (
                    source: sourceCode,
                    target: targetCode,
                    text: trimmed,
                    model: modelRef
                )

                var savedID: UUID?
                if shouldSaveHistory {
                    let item = TranslationHistoryItem(
                        id: UUID(),
                        createdAt: Date(),
                        sourceText: text,
                        translatedText: finalText,
                        sourceLanguage: sourceCode,
                        detectedLanguage: detectedSnapshot,
                        targetLanguage: targetCode,
                        modelRef: modelRef,
                        providerName: providerName,
                        modelName: modelName,
                        dictionary: nil
                    )
                    do {
                        let stored = try await TranslationHistoryStore.shared.append(
                            item,
                            expectedGeneration: historyGen,
                            limit: historyLimit
                        )
                        if stored && self.activeRequestID == requestID {
                            savedID = item.id
                            self.lastCompletedHistoryID = item.id
                            self.loadHistory()
                        }
                    } catch {
                        if self.activeRequestID == requestID {
                            self.bannerMessage = L10n.t("history.saveFailed")
                        }
                    }
                }

                if shouldLookupDictionary {
                    self.startDictionaryLookup(
                        word: trimmed,
                        targetLanguage: targetCode,
                        model: modelRef,
                        requestID: requestID,
                        historyItemID: savedID,
                        expectedHistoryGeneration: historyGen
                    )
                }
            } catch let error as AIClientError {
                guard self.activeRequestID == requestID else { return }
                self.flushPendingStreamText()
                if error == .cancelled {
                    return
                }
                if case .badRequest = error, useStream {
                    self.showNonStreamingRetry = true
                }
                self.status = .failed(error.localizedDescription)
            } catch is CancellationError {
                return
            } catch {
                guard self.activeRequestID == requestID else { return }
                self.flushPendingStreamText()
                self.status = .failed(L10n.t("ai.error.network"))
            }
        }
    }

    private func enqueueStreamChunk(_ chunk: String, requestID: UUID) {
        pendingStreamBuffer += chunk
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000) // ~40ms coalescing
            guard let self, self.activeRequestID == requestID else { return }
            self.flushPendingStreamText()
        }
    }

    private func flushPendingStreamText() {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingStreamBuffer.isEmpty else { return }
        translatedText += pendingStreamBuffer
        pendingStreamBuffer = ""
    }

    private func startDictionaryLookup(
        word: String,
        targetLanguage: String,
        model: ModelRef,
        requestID: UUID,
        historyItemID: UUID?,
        expectedHistoryGeneration: UInt64? = nil
    ) {
        dictionaryTask?.cancel()
        dictionaryState = .loading
        dictionaryTask = Task { [weak self] in
            guard let self else { return }
            let gen: UInt64
            if let expectedHistoryGeneration {
                gen = expectedHistoryGeneration
            } else {
                gen = await TranslationHistoryStore.shared.currentGeneration()
            }
            do {
                let entry = try await self.dictionaryService.lookup(
                    word: word,
                    targetLanguage: targetLanguage,
                    model: model
                )
                guard !Task.isCancelled, self.activeRequestID == requestID else { return }
                self.dictionaryState = .loaded(entry)
                if let historyItemID, self.translationConfig.effectiveHistoryEnabled {
                    try? await TranslationHistoryStore.shared.attachDictionary(
                        entry,
                        toItemID: historyItemID,
                        expectedGeneration: gen
                    )
                    self.loadHistory()
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.activeRequestID == requestID else { return }
                self.dictionaryState = .failed
            }
        }
    }
}
