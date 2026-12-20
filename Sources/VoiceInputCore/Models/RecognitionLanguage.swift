import Foundation

public enum RecognitionLanguage: String, CaseIterable, Codable, Sendable {
    case simplifiedChinese = "zh-CN"
    case traditionalChinese = "zh-TW"
    case english = "en-US"
    case japanese = "ja-JP"
    case korean = "ko-KR"

    public static let defaultLanguage: RecognitionLanguage = .simplifiedChinese

    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    public var displayName: String {
        switch self {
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
        case .simplifiedChinese: return "中文 (简)"
        case .traditionalChinese: return "中文 (繁)"
        case .english: return "EN"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }
}
