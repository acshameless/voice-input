import Foundation

public enum RecognitionLanguage: String, CaseIterable, Codable, Sendable {
    case auto = "auto"
    case chinese = "zh-CN"
    case english = "en-US"
    case japanese = "ja-JP"
    case korean = "ko-KR"
    case french = "fr-FR"

    public static let defaultLanguage: RecognitionLanguage = .auto

    /// Concrete locale used by Apple Speech (`SFSpeechRecognizer`), which requires a single locale.
    /// When `.auto` is selected, resolves to the system's preferred supported language (defaulting to zh-CN).
    public var locale: Locale {
        switch self {
        case .auto:
            return Self.preferredAppleLocale()
        case .english:
            return PersonalVoiceProfileStore.shared.accent.englishLocaleOverride ?? Locale(identifier: rawValue)
        default:
            return Locale(identifier: rawValue)
        }
    }

    /// ISO-639-1 language code for Whisper / Cloud Multilingual ASR. `nil` means full auto-detection.
    public var whisperLanguageCode: String? {
        switch self {
        case .auto: return nil
        case .chinese: return "zh"
        case .english: return "en"
        case .japanese: return "ja"
        case .korean: return "ko"
        case .french: return "fr"
        }
    }

    public var displayName: String {
        switch self {
        case .auto:
            return "Auto-Detect (Multilingual)"
        case .chinese:
            return "中文 (Chinese)"
        case .english:
            return "English"
        case .japanese:
            return "日本語 (Japanese)"
        case .korean:
            return "한국어 (Korean)"
        case .french:
            return "Français (French)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .auto: return "Auto"
        case .chinese: return "中文"
        case .english: return "EN"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .french: return "FR"
        }
    }

    private static func preferredAppleLocale() -> Locale {
        for preferred in Locale.preferredLanguages {
            let lower = preferred.lowercased()
            if lower.hasPrefix("zh") { return Locale(identifier: "zh-CN") }
            if lower.hasPrefix("ja") { return Locale(identifier: "ja-JP") }
            if lower.hasPrefix("ko") { return Locale(identifier: "ko-KR") }
            if lower.hasPrefix("fr") { return Locale(identifier: "fr-FR") }
            if lower.hasPrefix("en") { return Locale(identifier: "en-US") }
        }
        return Locale(identifier: "zh-CN")
    }
}
