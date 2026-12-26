import AppKit
import SwiftUI

/// Observable state bridge backing the native SwiftUI Atelier Settings window.
/// Syncs bidirectionally with `AppSettings`, `LocalASRModelManager`, and macOS permission states.
@MainActor
public final class SettingsViewModel: ObservableObject {
    public enum SidebarTab: String, CaseIterable, Identifiable {
        case speech = "Speech Models"
        case llm = "LLM Refinement"
        case history = "History"
        case general = "General"

        public var id: String { rawValue }
        public var icon: String {
            switch self {
            case .speech: return "waveform.and.mic"
            case .llm: return "sparkles"
            case .history: return "clock.arrow.circlepath"
            case .general: return "slider.horizontal.3"
            }
        }
    }

    /// The strictly curated Top 3 benchmark multilingual ASR cards.
    public enum TopASRCard: Int, CaseIterable, Identifiable {
        case qwen3 = 0        // #1 Benchmark: Alibaba DashScope Qwen3-ASR (ZH/EN/JA/KO code-switching)
        case localWhisper = 1 // #2 Local On-Device: Whisper Large v3 Turbo Q5 (Metal Flash-Attn)
        case fastCloud = 2    // #3 Ultra-Fast Cloud: SiliconFlow SenseVoiceSmall / Groq Whisper Turbo

        public var id: Int { rawValue }
    }

    @Published public var selectedTab: SidebarTab = .speech
    @Published public var expandedCard: TopASRCard = .qwen3

    // Shared settings state
    @Published public var activeEngine: ASREngine = .appleSpeech
    @Published public var language: RecognitionLanguage = .auto
    @Published public var hotkey: PushToTalkKey = .fn
    @Published public var downloadSource: ModelDownloadSource = .defaultSource

    // Local Whisper state
    @Published public var runtimeAvailable: Bool = LocalASRModelManager.isRuntimeAvailable
    @Published public var isInstallingRuntime: Bool = false
    @Published public var isLocalModelInstalled: Bool = false
    @Published public var isDownloadingModel: Bool = false
    @Published public var downloadProgress: Double = 0
    @Published public var downloadStatusText: String = ""

    // Card #1: Qwen3-ASR (DashScope) fields
    @Published public var qwenAPIKey: String = ""
    @Published public var qwenModel: String = "qwen3-asr-flash"
    @Published public var showQwenKey: Bool = false

    // Card #3: Ultra-Fast Cloud ASR fields (SiliconFlow / Groq / OpenAI / Custom)
    @Published public var fastCloudPreset: ASRProviderPreset = .siliconFlow
    @Published public var fastCloudBaseURL: String = "https://api.siliconflow.cn/v1"
    @Published public var fastCloudAPIKey: String = ""
    @Published public var fastCloudModel: String = "FunAudioLLM/SenseVoiceSmall"
    @Published public var showFastCloudKey: Bool = false

    // Speech status banner
    @Published public var isTestingASR: Bool = false
    @Published public var asrStatusMessage: String = ""
    @Published public var asrStatusIsError: Bool = false
    @Published public var asrStatusIsSuccess: Bool = false

    // LLM Refinement state
    @Published public var llmEnabled: Bool = false
    @Published public var sendVoiceProfileToLLM: Bool = false
    @Published public var llmPreset: LLMProviderPreset = .deepSeek
    @Published public var llmBaseURL: String = ""
    @Published public var llmAPIKey: String = ""
    @Published public var llmModel: String = ""
    @Published public var showLLMKey: Bool = false
    @Published public var isTestingLLM: Bool = false
    @Published public var llmStatusMessage: String = ""
    @Published public var llmStatusIsError: Bool = false
    @Published public var llmStatusIsSuccess: Bool = false

    // General: Custom vocabulary, Local Voice Profile & Sound feedback
    @Published public var customVocabulary: String = ""
    @Published public var soundFeedbackEnabled: Bool = true
    @Published public var autoPressEnter: Bool = true
    @Published public var smartAppProfilesEnabled: Bool = true
    @Published public var voiceIsolationEnabled: Bool = true
    @Published public var provisionalPreviewEnabled: Bool = true
    @Published public var accentProfile: AccentProfile = .standard
    @Published public var learnedTerms: [String] = []
    @Published public var learnedDictationCount: Int = 0
    @Published public var voiceprintFilterEnabled: Bool = true
    @Published public var voiceprintSamplesCount: Int = 0

    // LAN ASR Discovery
    @Published public var discoveredLANNodes: [DiscoveredLANNode] = []
    @Published public var isScanningLAN: Bool = false

    // Transcript Inbox & Clipboard History
    @Published public var inboxSegment: Int = 0 // 0 = Transcripts, 1 = Clipboard
    @Published public var historyRecords: [DictationRecord] = []
    @Published public var clipboardRecords: [ClipboardRecord] = []
    @Published public var historySearch: String = ""
    @Published public var copiedRecordID: UUID?
    @Published public var copiedClipboardID: UUID?

    // Permissions health
    @Published public var axGranted: Bool = false
    @Published public var micGranted: Bool = false
    @Published public var speechGranted: Bool = false

    private let settings: AppSettings
    private let refiner: LLMRefining
    private let modelManager: LocalASRModelManager
    private let historyStore: DictationHistoryStore
    private let clipboardStore: ClipboardHistoryStore
    private let whisperTester = WhisperTranscriptionService()
    private var settingsObserver: NSObjectProtocol?
    private var historyObserver: NSObjectProtocol?
    private var clipboardObserver: NSObjectProtocol?

    public var onSettingsChanged: (() -> Void)?
    public var onSelectHotkey: ((PushToTalkKey) -> Void)?
    public var onOpenPrivacy: ((String, Bool) -> Void)?

    public let featuredLocalModel = LocalWhisperModel.catalog[0]

    public init(
        settings: AppSettings = .shared,
        refiner: LLMRefining = LLMRefiner(),
        modelManager: LocalASRModelManager = .shared,
        historyStore: DictationHistoryStore = .shared,
        clipboardStore: ClipboardHistoryStore = .shared
    ) {
        self.settings = settings
        self.refiner = refiner
        self.modelManager = modelManager
        self.historyStore = historyStore
        self.clipboardStore = clipboardStore
        reloadFromSettings()
        refreshPermissions()

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .voiceInputSettingsDidChange,
            object: settings,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncExternalChanges()
            }
        }
        historyObserver = NotificationCenter.default.addObserver(
            forName: .voiceInputHistoryDidChange,
            object: historyStore,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.historyRecords = self?.historyStore.records ?? []
            }
        }
        clipboardObserver = NotificationCenter.default.addObserver(
            forName: .voiceInputClipboardHistoryDidChange,
            object: clipboardStore,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clipboardRecords = self?.clipboardStore.records ?? []
            }
        }
        LANASRDiscoveryService.shared.onNodesUpdated = { [weak self] nodes in
            Task { @MainActor [weak self] in
                self?.discoveredLANNodes = nodes
            }
        }
    }

    deinit {
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = historyObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = clipboardObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func reloadFromSettings() {
        activeEngine = settings.asrEngine
        language = settings.language
        hotkey = settings.pushToTalkKey
        downloadSource = settings.modelDownloadSource

        runtimeAvailable = LocalASRModelManager.isRuntimeAvailable
        isLocalModelInstalled = modelManager.isInstalled(featuredLocalModel)
        isDownloadingModel = modelManager.isDownloading(featuredLocalModel.id)

        // Hydrate Qwen3-ASR vs FastCloud fields from saved Cloud ASR config
        let savedASRURL = settings.asrBaseURL
        let savedPreset = ASRProviderPreset.detect(from: savedASRURL)
        if savedPreset == .dashScope {
            qwenAPIKey = settings.asrAPIKey
            qwenModel = settings.asrModel.isEmpty ? "qwen3-asr-flash" : settings.asrModel
        } else {
            fastCloudPreset = (savedPreset == .dashScope) ? .siliconFlow : savedPreset
            fastCloudBaseURL = savedASRURL
            fastCloudAPIKey = settings.asrAPIKey
            fastCloudModel = settings.asrModel
        }

        // Default expanded card reflects currently active engine
        switch activeEngine {
        case .localWhisper:
            expandedCard = .localWhisper
        case .whisperAPI:
            expandedCard = (savedPreset == .dashScope) ? .qwen3 : .fastCloud
        case .appleSpeech:
            expandedCard = isLocalModelInstalled ? .localWhisper : .qwen3
        }

        // LLM & General
        llmEnabled = settings.llmEnabled
        sendVoiceProfileToLLM = settings.sendVoiceProfileToLLM
        llmBaseURL = settings.llmBaseURL
        llmPreset = LLMProviderPreset.detect(from: llmBaseURL)
        llmAPIKey = settings.llmAPIKey
        llmModel = settings.llmModel
        customVocabulary = settings.customVocabulary
        soundFeedbackEnabled = settings.soundFeedbackEnabled
        autoPressEnter = settings.autoPressEnter
        smartAppProfilesEnabled = settings.smartAppProfilesEnabled
        voiceIsolationEnabled = settings.voiceIsolationEnabled
        provisionalPreviewEnabled = settings.provisionalPreviewEnabled
        accentProfile = PersonalVoiceProfileStore.shared.accent
        learnedTerms = PersonalVoiceProfileStore.shared.topLearnedTerms(limit: 12)
        learnedDictationCount = PersonalVoiceProfileStore.shared.totalDictations
        voiceprintFilterEnabled = PersonalVoiceProfileStore.shared.voiceprintFilterEnabled
        voiceprintSamplesCount = PersonalVoiceProfileStore.shared.voiceprintSamplesCount
        historyRecords = historyStore.records
        clipboardRecords = clipboardStore.records
    }

    public func selectAccentProfile(_ accent: AccentProfile) {
        accentProfile = accent
        PersonalVoiceProfileStore.shared.accent = accent
    }

    public func setVoiceprintFilterEnabled(_ enabled: Bool) {
        voiceprintFilterEnabled = enabled
        PersonalVoiceProfileStore.shared.voiceprintFilterEnabled = enabled
    }

    public func resetLocalVoiceProfile() {
        PersonalVoiceProfileStore.shared.reset()
        accentProfile = .standard
        learnedTerms = []
        learnedDictationCount = 0
        voiceprintFilterEnabled = true
        voiceprintSamplesCount = 0
    }

    public func saveCustomVocabulary(_ value: String) {
        customVocabulary = value
        settings.customVocabulary = value
    }

    public func setSoundFeedback(_ enabled: Bool) {
        soundFeedbackEnabled = enabled
        settings.soundFeedbackEnabled = enabled
    }

    public func setAutoPressEnter(_ enabled: Bool) {
        autoPressEnter = enabled
        settings.autoPressEnter = enabled
    }

    public func setSendVoiceProfileToLLM(_ enabled: Bool) {
        sendVoiceProfileToLLM = enabled
        settings.sendVoiceProfileToLLM = enabled
    }

    public func setSmartAppProfiles(_ enabled: Bool) {
        smartAppProfilesEnabled = enabled
        settings.smartAppProfilesEnabled = enabled
    }

    public func setVoiceIsolation(_ enabled: Bool) {
        voiceIsolationEnabled = enabled
        settings.voiceIsolationEnabled = enabled
    }

    public func setProvisionalPreview(_ enabled: Bool) {
        provisionalPreviewEnabled = enabled
        settings.provisionalPreviewEnabled = enabled
    }

    public func scanLANNodes() {
        isScanningLAN = true
        LANASRDiscoveryService.shared.startScanning()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            self?.isScanningLAN = false
        }
    }

    public func selectLANNode(_ node: DiscoveredLANNode) {
        fastCloudPreset = .localWhisper
        fastCloudBaseURL = node.baseURL
        if fastCloudAPIKey.isEmpty { fastCloudAPIKey = "lan" }
        fastCloudModel = "whisper-1"
        setASRStatus("Selected LAN node \(node.name) (\(node.baseURL))", isSuccess: true)
    }

    public var filteredClipboardHistory: [ClipboardRecord] {
        let q = historySearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return clipboardRecords }
        return clipboardRecords.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    public func copyRawHistoryRecord(_ record: DictationRecord) {
        guard let raw = record.rawText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(raw, forType: .string)
        copiedRecordID = record.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if self?.copiedRecordID == record.id { self?.copiedRecordID = nil }
        }
    }

    public func copyClipboardRecord(_ record: ClipboardRecord) {
        clipboardStore.restoreToSystemClipboard(record)
        copiedClipboardID = record.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if self?.copiedClipboardID == record.id { self?.copiedClipboardID = nil }
        }
    }

    public func deleteClipboardRecord(_ id: UUID) {
        clipboardStore.delete(id: id)
    }

    public func clearClipboardHistory() {
        clipboardStore.clearAll()
    }

    public var filteredHistory: [DictationRecord] {
        let q = historySearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return historyRecords }
        return historyRecords.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    public func copyHistoryRecord(_ record: DictationRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.text, forType: .string)
        copiedRecordID = record.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if self?.copiedRecordID == record.id {
                self?.copiedRecordID = nil
            }
        }
    }

    public func deleteHistoryRecord(_ id: UUID) {
        historyStore.delete(id: id)
    }

    public func clearHistory() {
        historyStore.clearAll()
    }

    public func syncExternalChanges() {
        activeEngine = settings.asrEngine
        language = settings.language
        hotkey = settings.pushToTalkKey
        downloadSource = settings.modelDownloadSource
        llmEnabled = settings.llmEnabled
        sendVoiceProfileToLLM = settings.sendVoiceProfileToLLM
        runtimeAvailable = LocalASRModelManager.isRuntimeAvailable
        isLocalModelInstalled = modelManager.isInstalled(featuredLocalModel)
        voiceprintFilterEnabled = PersonalVoiceProfileStore.shared.voiceprintFilterEnabled
        voiceprintSamplesCount = PersonalVoiceProfileStore.shared.voiceprintSamplesCount
        learnedDictationCount = PersonalVoiceProfileStore.shared.totalDictations
        refreshPermissions()
    }

    public func refreshPermissions() {
        axGranted = FnKeyMonitor.isAccessibilityGranted(prompt: false)
        let states = SpeechRecognizerService.currentPermissionStates()
        micGranted = (states.microphone == .authorized)
        speechGranted = (states.speech == .authorized)
    }

    public var activeEngineBadgeText: String {
        switch activeEngine {
        case .appleSpeech:
            return "Apple"
        case .localWhisper:
            return isLocalModelInstalled ? "Whisper" : "Apple"
        case .whisperAPI:
            let preset = ASRProviderPreset.detect(from: settings.asrBaseURL)
            if preset == .dashScope { return "Qwen3" }
            if preset == .siliconFlow { return "SenseVoice" }
            if preset == .groq { return "Groq" }
            return "Cloud"
        }
    }

    public func isCardActive(_ card: TopASRCard) -> Bool {
        switch card {
        case .qwen3:
            return activeEngine == .whisperAPI &&
                settings.isWhisperASRConfigured &&
                ASRProviderPreset.detect(from: settings.asrBaseURL) == .dashScope
        case .localWhisper:
            return activeEngine == .localWhisper && isLocalModelInstalled && runtimeAvailable
        case .fastCloud:
            return activeEngine == .whisperAPI &&
                settings.isWhisperASRConfigured &&
                ASRProviderPreset.detect(from: settings.asrBaseURL) != .dashScope
        }
    }

    // MARK: - Actions: Language & Hotkey

    public func selectLanguage(_ lang: RecognitionLanguage) {
        language = lang
        settings.language = lang
        setASRStatus("Language set to \(lang.displayName)", isSuccess: true)
        onSettingsChanged?()
    }

    public func selectHotkey(_ key: PushToTalkKey) {
        hotkey = key
        settings.pushToTalkKey = key
        onSelectHotkey?(key)
        onSettingsChanged?()
    }

    public func selectDownloadSource(_ source: ModelDownloadSource) {
        downloadSource = source
        settings.modelDownloadSource = source
    }

    public func switchToAppleSpeech() {
        settings.asrEngine = .appleSpeech
        activeEngine = .appleSpeech
        setASRStatus("Switched to Apple Speech (Built-in).", isSuccess: true)
        onSettingsChanged?()
    }

    // MARK: - Actions: Card #1 Qwen3-ASR

    public func testQwenASR() {
        let config = ASRConfiguration(
            baseURL: ASRProviderPreset.dashScope.baseURL ?? "https://dashscope.aliyuncs.com/compatible-mode/v1",
            apiKey: qwenAPIKey,
            model: qwenModel
        )
        runASRTest(config: config)
    }

    public func saveAndActivateQwenASR() {
        let key = qwenAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            setASRStatus("Please paste your Alibaba DashScope API Key.", isError: true)
            return
        }
        do {
            try settings.saveASRConfiguration(
                engine: .whisperAPI,
                baseURL: ASRProviderPreset.dashScope.baseURL ?? "https://dashscope.aliyuncs.com/compatible-mode/v1",
                apiKey: key,
                model: qwenModel
            )
            activeEngine = .whisperAPI
            setASRStatus("Qwen3-ASR (\(qwenModel)) is now active!", isSuccess: true)
            onSettingsChanged?()
        } catch {
            setASRStatus(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Actions: Card #2 Local Whisper

    public func installLocalRuntime() {
        guard !isInstallingRuntime else { return }
        isInstallingRuntime = true
        setASRStatus("Installing whisper.cpp Metal runtime via Homebrew…")
        LocalASRModelManager.installRuntimeViaHomebrew { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isInstallingRuntime = false
                self.runtimeAvailable = LocalASRModelManager.isRuntimeAvailable
                switch result {
                case .success:
                    self.setASRStatus("whisper.cpp Metal runtime ready!", isSuccess: true)
                case .failure(let err):
                    self.setASRStatus(err.localizedDescription, isError: true)
                }
                self.onSettingsChanged?()
            }
        }
    }

    public func activateLocalWhisper() {
        guard runtimeAvailable else {
            setASRStatus("Install the whisper.cpp Metal runtime first.", isError: true)
            return
        }
        guard isLocalModelInstalled else {
            setASRStatus("Download Whisper Large v3 Turbo first.", isError: true)
            return
        }
        settings.localWhisperModelID = featuredLocalModel.id
        settings.asrEngine = .localWhisper
        activeEngine = .localWhisper
        setASRStatus("Whisper Large v3 Turbo (On-Device Metal) is now active!", isSuccess: true)
        onSettingsChanged?()
    }

    public func downloadOrCancelLocalModel() {
        if isDownloadingModel {
            modelManager.cancelDownload(modelID: featuredLocalModel.id)
            isDownloadingModel = false
            downloadProgress = 0
            downloadStatusText = ""
            setASRStatus("Download cancelled.")
            return
        }

        isDownloadingModel = true
        downloadProgress = 0
        downloadStatusText = "Connecting to \(downloadSource.displayName)…"
        setASRStatus("Downloading \(featuredLocalModel.displayName) (\(featuredLocalModel.sizeDescription))…")

        modelManager.download(
            model: featuredLocalModel,
            source: downloadSource,
            onProgress: { [weak self] progress, receivedMB, totalMB in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.downloadProgress = progress
                    self.downloadStatusText = String(format: "%.0f%%  (%.1f / %.1f MB)", progress * 100, receivedMB, totalMB)
                }
            },
            onCompletion: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.isDownloadingModel = false
                    self.isLocalModelInstalled = self.modelManager.isInstalled(self.featuredLocalModel)
                    switch result {
                    case .success:
                        self.downloadProgress = 1.0
                        self.downloadStatusText = ""
                        self.settings.localWhisperModelID = self.featuredLocalModel.id
                        if self.runtimeAvailable {
                            self.settings.asrEngine = .localWhisper
                            self.activeEngine = .localWhisper
                            self.setASRStatus("Downloaded & activated Whisper Large v3 Turbo!", isSuccess: true)
                        } else {
                            self.setASRStatus("Model downloaded! Install runtime to activate.", isSuccess: true)
                        }
                        self.onSettingsChanged?()
                    case .failure(let error):
                        self.downloadStatusText = ""
                        self.setASRStatus("Download failed: \(error.localizedDescription)", isError: true)
                    }
                }
            }
        )
    }

    public func deleteLocalModel() {
        do {
            try modelManager.deleteModel(featuredLocalModel)
            isLocalModelInstalled = false
            if settings.asrEngine == .localWhisper {
                settings.asrEngine = .appleSpeech
                activeEngine = .appleSpeech
            }
            setASRStatus("Removed local Whisper model.")
            onSettingsChanged?()
        } catch {
            setASRStatus(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Actions: Card #3 Fast Cloud ASR

    public func selectFastCloudPreset(_ preset: ASRProviderPreset) {
        fastCloudPreset = preset
        if let url = preset.baseURL {
            fastCloudBaseURL = url
        }
        fastCloudModel = preset.suggestedModels.first ?? AppSettings.defaultASRModel
        if preset == .localWhisper && fastCloudAPIKey.isEmpty {
            fastCloudAPIKey = "local"
        }
        asrStatusMessage = ""
    }

    public func testFastCloudASR() {
        let config = ASRConfiguration(
            baseURL: fastCloudBaseURL,
            apiKey: fastCloudAPIKey,
            model: fastCloudModel
        )
        runASRTest(config: config)
    }

    public func saveAndActivateFastCloudASR() {
        let key = fastCloudAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            setASRStatus("Please paste your API Key.", isError: true)
            return
        }
        do {
            try settings.saveASRConfiguration(
                engine: .whisperAPI,
                baseURL: fastCloudBaseURL,
                apiKey: key,
                model: fastCloudModel
            )
            activeEngine = .whisperAPI
            setASRStatus("Cloud ASR (\(fastCloudModel)) is now active!", isSuccess: true)
            onSettingsChanged?()
        } catch {
            setASRStatus(error.localizedDescription, isError: true)
        }
    }

    private func runASRTest(config: ASRConfiguration) {
        guard !isTestingASR else { return }
        isTestingASR = true
        setASRStatus("Testing ASR endpoint…")
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer { self.isTestingASR = false }
            do {
                let res = try await self.whisperTester.testConnection(configuration: config)
                self.setASRStatus("Connected: \(res)", isSuccess: true)
            } catch {
                self.setASRStatus(error.localizedDescription, isError: true)
            }
        }
    }

    private func setASRStatus(_ message: String, isSuccess: Bool = false, isError: Bool = false) {
        asrStatusMessage = message
        asrStatusIsSuccess = isSuccess
        asrStatusIsError = isError
    }

    // MARK: - Actions: LLM Refinement

    public func toggleLLMEnabled(_ enabled: Bool) {
        if enabled {
            if !settings.isLLMConfigured {
                let key = llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
                if key.isEmpty {
                    llmEnabled = false
                    setLLMStatus("Paste an API Key first to enable LLM Refinement.", isError: true)
                    return
                }
                do {
                    try settings.saveLLMConfiguration(baseURL: llmBaseURL, apiKey: key, model: llmModel)
                } catch {
                    llmEnabled = false
                    setLLMStatus(error.localizedDescription, isError: true)
                    return
                }
            }
            settings.llmEnabled = true
            llmEnabled = true
            setLLMStatus("LLM Refinement enabled.", isSuccess: true)
        } else {
            settings.llmEnabled = false
            llmEnabled = false
            setLLMStatus("LLM Refinement disabled.")
        }
        onSettingsChanged?()
    }

    public func selectLLMPreset(_ preset: LLMProviderPreset) {
        llmPreset = preset
        if let url = preset.baseURL {
            llmBaseURL = url
        }
        llmModel = preset.suggestedModels.first ?? AppSettings.defaultModel
        if preset == .ollama && llmAPIKey.isEmpty {
            llmAPIKey = "ollama"
        }
        llmStatusMessage = ""
    }

    public func testLLMConnection() {
        guard !isTestingLLM else { return }
        isTestingLLM = true
        setLLMStatus("Testing LLM connection…")
        let config = LLMConfiguration(baseURL: llmBaseURL, apiKey: llmAPIKey, model: llmModel)
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer { self.isTestingLLM = false }
            do {
                let output = try await self.refiner.testConnection(configuration: config)
                self.setLLMStatus("Connected! Sample: \(output)", isSuccess: true)
            } catch {
                self.setLLMStatus(error.localizedDescription, isError: true)
            }
        }
    }

    public func saveLLMSettings() {
        do {
            try settings.saveLLMConfiguration(baseURL: llmBaseURL, apiKey: llmAPIKey, model: llmModel)
            let shouldEnable = llmEnabled && settings.isLLMConfigured
            settings.llmEnabled = shouldEnable
            llmEnabled = shouldEnable
            if settings.llmAPIKey.isEmpty {
                setLLMStatus("Saved (API Key removed from Keychain).", isSuccess: true)
            } else {
                setLLMStatus("LLM settings saved.", isSuccess: true)
            }
            onSettingsChanged?()
        } catch {
            setLLMStatus(error.localizedDescription, isError: true)
        }
    }

    private func setLLMStatus(_ message: String, isSuccess: Bool = false, isError: Bool = false) {
        llmStatusMessage = message
        llmStatusIsSuccess = isSuccess
        llmStatusIsError = isError
    }
}

