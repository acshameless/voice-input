import Foundation

public enum RecognitionLanguage: String, CaseIterable, Codable, Sendable {
    case auto = "auto"
    case simplifiedChinese = "zh-CN"
    case traditionalChinese = "zh-TW"
    case english = "en-US"
    case japanese = "ja-JP"
    case korean = "ko-KR"

    public static let defaultLanguage: RecognitionLanguage = .auto

    /// Concrete locale used by Apple Speech (`SFSpeechRecognizer`), which requires a single locale.
    /// When `.auto` is selected, resolves to the system's preferred supported language (defaulting to zh-CN).
    public var locale: Locale {
        switch self {
        case .auto:
            return Self.preferredAppleLocale()
        default:
            return Locale(identifier: rawValue)
        }
    }

    /// ISO-639-1 language code for Whisper / Cloud Multilingual ASR. `nil` means full auto-detection.
    public var whisperLanguageCode: String? {
        switch self {
        case .auto: return nil
        case .simplifiedChinese, .traditionalChinese: return "zh"
        case .english: return "en"
        case .japanese: return "ja"
        case .korean: return "ko"
        }
    }

    public var displayName: String {
        switch self {
        case .auto:
            return "Auto-Detect (Multilingual)"
        case .simplifiedChinese:
            return "简体中文 (Simplified Chinese)"
        case .traditionalChinese:
            return "繁體中文 (Traditional Chinese)"
        case .english:
            return "English"
        case .japanese:
            return "日本語 (Japanese)"
        case .korean:
            return "한국어 (Korean)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .auto: return "Auto"
        case .simplifiedChinese: return "中文 (简)"
        case .traditionalChinese: return "中文 (繁)"
        case .english: return "EN"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    private static func preferredAppleLocale() -> Locale {
        for preferred in Locale.preferredLanguages {
            let lower = preferred.lowercased()
            if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") {
                return Locale(identifier: "zh-TW")
            }
            if lower.hasPrefix("zh") { return Locale(identifier: "zh-CN") }
            if lower.hasPrefix("ja") { return Locale(identifier: "ja-JP") }
            if lower.hasPrefix("ko") { return Locale(identifier: "ko-KR") }
            if lower.hasPrefix("en") { return Locale(identifier: "en-US") }
        }
        return Locale(identifier: "zh-CN")
    }
}
