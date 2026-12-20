import Foundation

public final class AppSettings {
    public static let shared = AppSettings()

    public enum Keys {
        public static let language = "VoiceInput.recognitionLanguage"
        public static let llmEnabled = "VoiceInput.llmEnabled"
        public static let llmBaseURL = "VoiceInput.llmBaseURL"
        public static let llmAPIKey = "VoiceInput.llmAPIKey"
        public static let llmModel = "VoiceInput.llmModel"
    }

    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gpt-4o-mini"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
            defaults.string(forKey: Keys.llmAPIKey) ?? ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                defaults.removeObject(forKey: Keys.llmAPIKey)
            } else {
                defaults.set(trimmed, forKey: Keys.llmAPIKey)
            }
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

    public var isLLMConfigured: Bool {
        !llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !llmModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var shouldUseLLM: Bool {
        llmEnabled && isLLMConfigured
    }
}
