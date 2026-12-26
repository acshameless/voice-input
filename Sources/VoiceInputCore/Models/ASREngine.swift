import Foundation

public enum ASREngine: String, CaseIterable, Codable, Sendable {
    case appleSpeech = "appleSpeech"
    case localWhisper = "localWhisper"
    case whisperAPI = "whisperAPI"

    public static let defaultEngine: ASREngine = .appleSpeech

    public var displayName: String {
        switch self {
        case .appleSpeech: return "Apple Speech (Built-in)"
        case .localWhisper: return "Local Offline Whisper (On-Device)"
        case .whisperAPI: return "Cloud Multilingual ASR (API)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .appleSpeech: return "Apple Speech"
        case .localWhisper: return "Local Whisper"
        case .whisperAPI: return "Cloud ASR"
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
    case dashScope = 1
    case siliconFlow = 2
    case openAI = 3
    case localWhisper = 4
    case custom = 5

    public var title: String {
        switch self {
        case .groq: return "Groq (Whisper Large v3 Turbo · Fastest)"
        case .dashScope: return "Alibaba DashScope (Qwen3-ASR · Top CJK+EN+JA+KO)"
        case .siliconFlow: return "SiliconFlow (SenseVoiceSmall · China Low-Latency)"
        case .openAI: return "OpenAI (GPT-4o Transcribe / Whisper)"
        case .localWhisper: return "Local Whisper HTTP Server"
        case .custom: return "Custom (OpenAI Compatible)"
        }
    }

    public var baseURL: String? {
        switch self {
        case .groq: return "https://api.groq.com/openai/v1"
        case .dashScope: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .siliconFlow: return "https://api.siliconflow.cn/v1"
        case .openAI: return "https://api.openai.com/v1"
        case .localWhisper: return "http://localhost:8080/v1"
        case .custom: return nil
        }
    }

    public var suggestedModels: [String] {
        switch self {
        case .groq: return ["whisper-large-v3-turbo", "whisper-large-v3"]
        case .dashScope: return ["qwen3-asr-flash", "paraformer-v2"]
        case .siliconFlow: return ["FunAudioLLM/SenseVoiceSmall", "TeleAI/TeleSpeechASR"]
        case .openAI: return ["gpt-4o-transcribe", "gpt-4o-mini-transcribe", "whisper-1"]
        case .localWhisper: return ["whisper-1", "large-v3-turbo"]
        case .custom: return ["whisper-large-v3-turbo"]
        }
    }

    public static func detect(from baseURL: String) -> ASRProviderPreset {
        let lower = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("api.groq.com") { return .groq }
        if lower.contains("dashscope.aliyuncs.com") { return .dashScope }
        if lower.contains("siliconflow.cn") { return .siliconFlow }
        if lower.contains("api.openai.com") { return .openAI }
        if lower.contains("localhost") || lower.contains("127.0.0.1") { return .localWhisper }
        return .custom
    }
}

/// Selectable model mirror source so users in China (ModelScope / HF-Mirror) and global users (Hugging Face)
/// can download local Whisper weights at full speed.
public enum ModelDownloadSource: String, CaseIterable, Codable, Sendable {
    case modelScope = "modelScope"
    case hfMirror = "hfMirror"
    case huggingFace = "huggingFace"

    public static var defaultSource: ModelDownloadSource {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? ""
        let region = Locale.current.region?.identifier.uppercased() ?? ""
        if region == "CN" || preferred.hasPrefix("zh-hans") || preferred.hasPrefix("zh-cn") {
            return .modelScope
        }
        return .huggingFace
    }

    public var displayName: String {
        switch self {
        case .modelScope: return "ModelScope (魔搭社区 · 中国高速)"
        case .hfMirror: return "HF-Mirror (中国镜像)"
        case .huggingFace: return "Hugging Face (Global)"
        }
    }

    public var fallbackSources: [ModelDownloadSource] {
        switch self {
        case .modelScope: return [.hfMirror, .huggingFace]
        case .hfMirror: return [.modelScope, .huggingFace]
        case .huggingFace: return [.hfMirror, .modelScope]
        }
    }
}

/// Curated on-device GGML Whisper models downloadable directly from Settings.
public struct LocalWhisperModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let filename: String
    public let sizeDescription: String
    public let detailDescription: String
    public let expectedMinBytes: Int64

    public init(
        id: String,
        displayName: String,
        filename: String,
        sizeDescription: String,
        detailDescription: String,
        expectedMinBytes: Int64
    ) {
        self.id = id
        self.displayName = displayName
        self.filename = filename
        self.sizeDescription = sizeDescription
        self.detailDescription = detailDescription
        self.expectedMinBytes = expectedMinBytes
    }

    public var modelScopeURL: URL {
        URL(string: "https://modelscope.cn/models/iceCream2025/whisper.cpp/resolve/master/\(filename)")!
    }

    public var huggingFaceURL: URL {
        URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(filename)")!
    }

    public var mirrorURL: URL {
        URL(string: "https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main/\(filename)")!
    }

    public func downloadURL(for source: ModelDownloadSource) -> URL {
        switch source {
        case .modelScope: return modelScopeURL
        case .hfMirror: return mirrorURL
        case .huggingFace: return huggingFaceURL
        }
    }

    public static let catalog: [LocalWhisperModel] = [
        LocalWhisperModel(
            id: "large-v3-turbo-q5_0",
            displayName: "Whisper Large v3 Turbo (Q5) ★ Default",
            filename: "ggml-large-v3-turbo-q5_0.bin",
            sizeDescription: "547 MB",
            detailDescription: "Benchmark #1 Speed × Accuracy • ZH/EN/JA/KO • Metal Flash-Attn",
            expectedMinBytes: 500_000_000
        ),
        LocalWhisperModel(
            id: "large-v3-turbo-q8_0",
            displayName: "Whisper Large v3 Turbo (Q8)",
            filename: "ggml-large-v3-turbo-q8_0.bin",
            sizeDescription: "834 MB",
            detailDescription: "Highest on-device fidelity • Near-FP16 multilingual accuracy",
            expectedMinBytes: 750_000_000
        ),
        LocalWhisperModel(
            id: "small",
            displayName: "Whisper Small",
            filename: "ggml-small.bin",
            sizeDescription: "466 MB",
            detailDescription: "Balanced multilingual • Light memory footprint",
            expectedMinBytes: 400_000_000
        ),
        LocalWhisperModel(
            id: "base",
            displayName: "Whisper Base",
            filename: "ggml-base.bin",
            sizeDescription: "142 MB",
            detailDescription: "Ultra-lightweight • Fastest download for quick testing",
            expectedMinBytes: 100_000_000
        )
    ]

    public static func find(id: String) -> LocalWhisperModel {
        catalog.first(where: { $0.id == id }) ?? catalog[0]
    }
}
