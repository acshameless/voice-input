import Foundation

public enum ASREngine: String, CaseIterable, Codable, Sendable {
    case appleSpeech = "appleSpeech"
    case whisperAPI = "whisperAPI"

    public static let defaultEngine: ASREngine = .appleSpeech

    public var displayName: String {
        switch self {
        case .appleSpeech: return "Apple Speech (Built-in)"
        case .whisperAPI: return "Multilingual ASR (Whisper / SenseVoice)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .appleSpeech: return "Apple Speech"
        case .whisperAPI: return "Multilingual ASR"
        }
    }
}

public struct ASRConfiguration: Equatable, Sendable {
    public let baseURL: String
    public let apiKey: String
    public let model: String

    public init(baseURL: String, apiKey: String, model: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
    }
}

public enum ASRProviderPreset: Int, CaseIterable {
    case groq = 0
    case siliconFlow = 1
    case openAI = 2
    case localWhisper = 3
    case custom = 4

    public var title: String {
        switch self {
        case .groq: return "Groq (Whisper Large v3 Turbo)"
        case .siliconFlow: return "SiliconFlow (SenseVoice CJK+EN+JA+KO)"
        case .openAI: return "OpenAI (GPT-4o Transcribe / Whisper)"
        case .localWhisper: return "Local Whisper Server"
        case .custom: return "Custom (OpenAI Compatible)"
        }
    }

    public var baseURL: String? {
        switch self {
        case .groq: return "https://api.groq.com/openai/v1"
        case .siliconFlow: return "https://api.siliconflow.cn/v1"
        case .openAI: return "https://api.openai.com/v1"
        case .localWhisper: return "http://localhost:8080/v1"
        case .custom: return nil
        }
    }

    public var suggestedModels: [String] {
        switch self {
        case .groq: return ["whisper-large-v3-turbo", "whisper-large-v3"]
        case .siliconFlow: return ["FunAudioLLM/SenseVoiceSmall", "TeleAI/TeleSpeechASR"]
        case .openAI: return ["gpt-4o-mini-transcribe", "gpt-4o-transcribe", "whisper-1"]
        case .localWhisper: return ["whisper-1", "large-v3-turbo"]
        case .custom: return ["whisper-large-v3-turbo"]
        }
    }

    public static func detect(from baseURL: String) -> ASRProviderPreset {
        let lower = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("api.groq.com") { return .groq }
        if lower.contains("siliconflow.cn") { return .siliconFlow }
        if lower.contains("api.openai.com") { return .openAI }
        if lower.contains("localhost") || lower.contains("127.0.0.1") { return .localWhisper }
        return .custom
    }
}
