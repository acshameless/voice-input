import Foundation

public struct LLMConfiguration: Equatable, Sendable {
    public let baseURL: String
    public let apiKey: String
    public let model: String

    public init(baseURL: String, apiKey: String, model: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
    }
}

public extension Notification.Name {
    static let voiceInputSettingsDidChange = Notification.Name("VoiceInput.settingsDidChange")
}

public final class AppSettings {
    public static let shared = AppSettings()

    public enum Keys {
        public static let language = "VoiceInput.recognitionLanguage"
        public static let uiLanguage = "VoiceInput.uiLanguage"
        public static let pushToTalkKey = "VoiceInput.pushToTalkKey"
        public static let asrEngine = "VoiceInput.asrEngine"
        public static let localWhisperModelID = "VoiceInput.localWhisperModelID"
        public static let modelDownloadSource = "VoiceInput.modelDownloadSource"
        public static let customVocabulary = "VoiceInput.customVocabulary"
        public static let soundFeedbackEnabled = "VoiceInput.soundFeedbackEnabled"
        public static let autoPressEnter = "VoiceInput.autoPressEnter"
        public static let sendVoiceProfileToLLM = "VoiceInput.sendVoiceProfileToLLM"
        public static let didShowAutoEnterOnboarding = "VoiceInput.didShowAutoEnterOnboarding"
        public static let smartAppProfilesEnabled = "VoiceInput.smartAppProfilesEnabled"
        public static let voiceIsolationEnabled = "VoiceInput.voiceIsolationEnabledV2"
        public static let provisionalPreviewEnabled = "VoiceInput.provisionalPreviewEnabled"
        public static let historyLimit = "VoiceInput.historyLimit"
        public static let asrBaseURL = "VoiceInput.asrBaseURL"
        public static let asrAPIKey = "VoiceInput.asrAPIKey"
        public static let asrModel = "VoiceInput.asrModel"
        public static let llmEnabled = "VoiceInput.llmEnabled"
        public static let llmBaseURL = "VoiceInput.llmBaseURL"
        public static let llmAPIKey = "VoiceInput.llmAPIKey"
        public static let llmModel = "VoiceInput.llmModel"
    }

    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gpt-4o-mini"
    public static let defaultASRBaseURL = "https://api.groq.com/openai/v1"
    public static let defaultASRModel = "whisper-large-v3-turbo"
    public static let defaultLocalWhisperModelID = "large-v3-turbo-q5_0"

    private let defaults: UserDefaults
    private let secretStore: SecretStoring

    public private(set) var lastSecretError: KeychainError?

    public init(
        defaults: UserDefaults = .standard,
        secretStore: SecretStoring = KeychainSecretStore()
    ) {
        self.defaults = defaults
        self.secretStore = secretStore
        migrateLegacyAPIKeyIfNeeded()
    }

    public var uiLanguage: AppUILanguage {
        get {
            guard let raw = defaults.string(forKey: Keys.uiLanguage),
                  let lang = AppUILanguage(rawValue: raw) else {
                return AppUILanguage.defaultLanguage
            }
            return lang
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.uiLanguage)
            notifySettingsChanged()
        }
    }

    public var language: RecognitionLanguage {
        get {
            guard let raw = defaults.string(forKey: Keys.language),
                  let lang = RecognitionLanguage(rawValue: raw) else {
                return .defaultLanguage
            }
            return lang
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.language)
            notifySettingsChanged()
        }
    }

    public var pushToTalkKey: PushToTalkKey {
        get {
            guard let raw = defaults.string(forKey: Keys.pushToTalkKey),
                  let key = PushToTalkKey(rawValue: raw) else {
                return .defaultKey
            }
            return key
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.pushToTalkKey)
            notifySettingsChanged()
        }
    }

    public var asrEngine: ASREngine {
        get {
            guard let raw = defaults.string(forKey: Keys.asrEngine),
                  let engine = ASREngine(rawValue: raw) else {
                return .defaultEngine
            }
            return engine
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.asrEngine)
            notifySettingsChanged()
        }
    }

    public var localWhisperModelID: String {
        get {
            if let value = defaults.string(forKey: Keys.localWhisperModelID), !value.isEmpty {
                return value
            }
            return Self.defaultLocalWhisperModelID
        }
        set {
            defaults.set(newValue, forKey: Keys.localWhisperModelID)
            notifySettingsChanged()
        }
    }

    public var modelDownloadSource: ModelDownloadSource {
        get {
            guard let raw = defaults.string(forKey: Keys.modelDownloadSource),
                  let source = ModelDownloadSource(rawValue: raw) else {
                return .defaultSource
            }
            return source
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.modelDownloadSource)
            notifySettingsChanged()
        }
    }

    public var customVocabulary: String {
        get { defaults.string(forKey: Keys.customVocabulary) ?? "" }
        set {
            defaults.set(newValue, forKey: Keys.customVocabulary)
            notifySettingsChanged()
        }
    }

    public var customVocabularyTerms: [String] {
        customVocabulary
            .components(separatedBy: CharacterSet(charactersIn: ",，\n;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public var soundFeedbackEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.soundFeedbackEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.soundFeedbackEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.soundFeedbackEnabled)
            notifySettingsChanged()
        }
    }

    public var autoPressEnter: Bool {
        get {
            if defaults.object(forKey: Keys.autoPressEnter) == nil { return true }
            return defaults.bool(forKey: Keys.autoPressEnter)
        }
        set {
            defaults.set(newValue, forKey: Keys.autoPressEnter)
            notifySettingsChanged()
        }
    }

    /// Explicit opt-in privacy toggle (default `false`): only when enabled are local custom
    /// vocabulary, learned terms, and accent hints appended to cloud LLM system prompts.
    public var sendVoiceProfileToLLM: Bool {
        get {
            defaults.bool(forKey: Keys.sendVoiceProfileToLLM)
        }
        set {
            defaults.set(newValue, forKey: Keys.sendVoiceProfileToLLM)
            notifySettingsChanged()
        }
    }

    public var didShowAutoEnterOnboarding: Bool {
        get {
            defaults.bool(forKey: Keys.didShowAutoEnterOnboarding)
        }
        set {
            defaults.set(newValue, forKey: Keys.didShowAutoEnterOnboarding)
        }
    }

    /// Smart Per-App Profiles (default `true`): suppresses accidental Auto-Enter in Terminals/IDEs/Docs.
    public var smartAppProfilesEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.smartAppProfilesEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.smartAppProfilesEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.smartAppProfilesEnabled)
            notifySettingsChanged()
        }
    }

    /// macOS VoiceProcessingIO neural noise suppression (default `false` — opt-in experimental;
    /// VoiceProcessingIO creates a 3ch aggregate device on some Mac setups that can duck audio or stall).
    public var voiceIsolationEnabled: Bool {
        get {
            defaults.bool(forKey: Keys.voiceIsolationEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.voiceIsolationEnabled)
            notifySettingsChanged()
        }
    }

    /// Dual-stage Provisional -> Committed live preview while using batch engines (Local Whisper / Cloud / LAN).
    public var provisionalPreviewEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.provisionalPreviewEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.provisionalPreviewEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.provisionalPreviewEnabled)
            notifySettingsChanged()
        }
    }

    /// Configurable Transcript Inbox capacity (default 100; options: 50 / 100 / 200 / 500).
    public var historyLimit: Int {
        get {
            let stored = defaults.integer(forKey: Keys.historyLimit)
            return stored > 0 ? stored : 100
        }
        set {
            let clamped = max(20, min(1000, newValue))
            defaults.set(clamped, forKey: Keys.historyLimit)
            DictationHistoryStore.shared.trimToLimit(clamped)
            notifySettingsChanged()
        }
    }

    public var isLocalWhisperReady: Bool {
        LocalASRModelManager.isRuntimeAvailable &&
        LocalASRModelManager.shared.installedModelURL(id: localWhisperModelID) != nil
    }

    public var isUsingNonAppleASR: Bool {
        (asrEngine == .localWhisper && isLocalWhisperReady) ||
        (asrEngine == .whisperAPI && isWhisperASRConfigured)
    }

    public var asrBaseURL: String {
        get {
            if let value = defaults.string(forKey: Keys.asrBaseURL), !value.isEmpty {
                return value
            }
            return Self.defaultASRBaseURL
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.asrBaseURL)
        }
    }

    public var asrAPIKey: String {
        get {
            switch secretStore.readSecret(account: Keys.asrAPIKey) {
            case .success(let value):
                return value ?? ""
            case .failure(let error):
                lastSecretError = error
                return ""
            }
        }
        set {
            try? setASRAPIKey(newValue)
        }
    }

    public var asrModel: String {
        get {
            if let value = defaults.string(forKey: Keys.asrModel), !value.isEmpty {
                return value
            }
            return Self.defaultASRModel
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.asrModel)
        }
    }

    public var asrConfiguration: ASRConfiguration {
        ASRConfiguration(baseURL: asrBaseURL, apiKey: asrAPIKey, model: asrModel)
    }

    public var isWhisperASRConfigured: Bool {
        !asrBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !asrAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !asrModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func setASRAPIKey(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let result: Result<Void, KeychainError>
        if trimmed.isEmpty {
            result = secretStore.deleteSecret(account: Keys.asrAPIKey)
        } else {
            result = secretStore.saveSecret(trimmed, account: Keys.asrAPIKey)
        }
        switch result {
        case .success:
            lastSecretError = nil
        case .failure(let error):
            lastSecretError = error
            throw error
        }
    }

    public func saveASRConfiguration(engine: ASREngine, baseURL: String, apiKey: String, model: String) throws {
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.isEmpty {
            _ = try WhisperTranscriptionService.validatedTranscriptionURL(baseURL: trimmedURL)
        }
        try setASRAPIKey(apiKey)
        self.asrBaseURL = trimmedURL
        self.asrModel = model
        self.asrEngine = engine
        notifySettingsChanged()
    }

    public var llmEnabled: Bool {
        get { defaults.bool(forKey: Keys.llmEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.llmEnabled)
            notifySettingsChanged()
        }
    }

    public var llmBaseURL: String {
        get {
            if let value = defaults.string(forKey: Keys.llmBaseURL), !value.isEmpty {
                return value
            }
            return Self.defaultBaseURL
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.set(trimmed, forKey: Keys.llmBaseURL)
        }
    }

    public var llmAPIKey: String {
        get {
            migrateLegacyAPIKeyIfNeeded()
            switch secretStore.readSecret(account: Keys.llmAPIKey) {
            case .success(let value):
                lastSecretError = nil
                return value ?? ""
            case .failure(let error):
                lastSecretError = error
                NSLog("VoiceInput: Failed to read API key from Keychain: \(error.localizedDescription)")
                return ""
            }
        }
        set {
            try? setLLMAPIKey(newValue)
        }
    }

    public var llmModel: String {
        get {
            if let value = defaults.string(forKey: Keys.llmModel), !value.isEmpty {
                return value
            }
            return Self.defaultModel
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.set(trimmed, forKey: Keys.llmModel)
        }
    }

    public var llmConfiguration: LLMConfiguration {
        LLMConfiguration(baseURL: llmBaseURL, apiKey: llmAPIKey, model: llmModel)
    }

    public var isLLMConfigured: Bool {
        !llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !llmModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var shouldUseLLM: Bool {
        llmEnabled && isLLMConfigured
    }

    /// Saves or clears the API key in Keychain first, propagating any Keychain failure.
    /// Only removes any legacy UserDefaults copy after the Keychain operation succeeds.
    public func setLLMAPIKey(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let result: Result<Void, KeychainError>
        if trimmed.isEmpty {
            result = secretStore.deleteSecret(account: Keys.llmAPIKey)
        } else {
            result = secretStore.saveSecret(trimmed, account: Keys.llmAPIKey)
        }

        switch result {
        case .success:
            lastSecretError = nil
            defaults.removeObject(forKey: Keys.llmAPIKey)
        case .failure(let error):
            lastSecretError = error
            throw error
        }
    }

    /// Atomically validates and saves LLM settings: Keychain operation must succeed
    /// before Base URL and Model are updated in UserDefaults, preventing "new URL + old Key" mismatch.
    public func saveLLMConfiguration(baseURL: String, apiKey: String, model: String) throws {
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.isEmpty {
            _ = try LLMRefiner.validatedEndpointURL(baseURL: trimmedURL)
        }

        try setLLMAPIKey(apiKey)
        self.llmBaseURL = trimmedURL
        self.llmModel = model
        notifySettingsChanged()
    }

    private func notifySettingsChanged() {
        NotificationCenter.default.post(name: .voiceInputSettingsDidChange, object: self)
    }

    private func migrateLegacyAPIKeyIfNeeded() {
        guard let legacy = defaults.string(forKey: Keys.llmAPIKey) else { return }
        let trimmed = legacy.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: Keys.llmAPIKey)
            return
        }

        switch secretStore.saveSecret(trimmed, account: Keys.llmAPIKey) {
        case .success:
            lastSecretError = nil
            defaults.removeObject(forKey: Keys.llmAPIKey)
        case .failure(let error):
            lastSecretError = error
            NSLog("VoiceInput: Failed to migrate legacy API key to Keychain: \(error.localizedDescription)")
        }
    }
}
