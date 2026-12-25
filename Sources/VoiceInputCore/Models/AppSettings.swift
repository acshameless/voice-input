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

public final class AppSettings {
    public static let shared = AppSettings()

    public enum Keys {
        public static let language = "VoiceInput.recognitionLanguage"
        public static let pushToTalkKey = "VoiceInput.pushToTalkKey"
        public static let llmEnabled = "VoiceInput.llmEnabled"
        public static let llmBaseURL = "VoiceInput.llmBaseURL"
        public static let llmAPIKey = "VoiceInput.llmAPIKey"
        public static let llmModel = "VoiceInput.llmModel"
    }

    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gpt-4o-mini"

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
        }
    }

    public var llmEnabled: Bool {
        get { defaults.bool(forKey: Keys.llmEnabled) }
        set { defaults.set(newValue, forKey: Keys.llmEnabled) }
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
