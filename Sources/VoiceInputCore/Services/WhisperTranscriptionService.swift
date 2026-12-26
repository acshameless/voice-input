import AVFoundation
import Foundation

public enum WhisperASRError: LocalizedError, Equatable {
    case microphoneNotAuthorized
    case invalidBaseURL
    case insecureBaseURL
    case missingAPIKey
    case missingModel
    case audioEngineFailed(String)
    case httpError(statusCode: Int, message: String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .microphoneNotAuthorized:
            return "Microphone permission is not granted."
        case .invalidBaseURL:
            return "Invalid ASR API Base URL."
        case .insecureBaseURL:
            return "Insecure HTTP URL is only allowed for localhost/loopback endpoints."
        case .missingAPIKey:
            return "ASR API Key is empty."
        case .missingModel:
            return "ASR Model name is empty."
        case .audioEngineFailed(let msg):
            return "Audio capture failed: \(msg)"
        case .httpError(let code, let msg):
            return "ASR HTTP \(code): \(msg)"
        case .emptyResponse:
            return "ASR returned an empty transcript."
        }
    }
}

/// Blocks cross-origin or HTTPS-downgrade redirects on Cloud ASR uploads.
private final class StrictASRRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let originalURL = task.originalRequest?.url,
              let targetURL = request.url,
              LLMRefiner.isRedirectAllowed(from: originalURL, to: targetURL) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Multilingual Cloud ASR service supporting both OpenAI-compatible `/audio/transcriptions`
/// (Groq Whisper, OpenAI gpt-4o-transcribe/whisper-1, SiliconFlow SenseVoiceSmall, local HTTP)
/// and Alibaba DashScope `qwen3-asr` (`/chat/completions` with `input_audio` Base64).
/// Uses `FastPCMAudioRecorder` for instant key-down capture with zero MainActor blocking.
public final class WhisperTranscriptionService: SpeechRecognizing, @unchecked Sendable {
    public var onPartialResult: ((UInt64, String) -> Void)?
    public var onAudioLevel: ((UInt64, Double) -> Void)?
    public var onError: ((UInt64, Error) -> Void)?

    private let settings: AppSettings
    private let session: URLSession
    private let redirectDelegate: StrictASRRedirectDelegate
    private let recorder: FastPCMAudioRecorder
    private let stateQueue = DispatchQueue(label: "com.voiceinput.whisper.state")
    private var currentSessionID: UInt64 = 0
    private var sessionLanguages: [UInt64: RecognitionLanguage] = [:]

    public init(
        settings: AppSettings = .shared,
        recorder: FastPCMAudioRecorder = FastPCMAudioRecorder(),
        session: URLSession? = nil
    ) {
        self.settings = settings
        self.recorder = recorder
        let delegate = StrictASRRedirectDelegate()
        self.redirectDelegate = delegate
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.waitsForConnectivity = false
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        }
    }

    public func prewarm() {
        recorder.prewarm()
    }

    public static func validatedTranscriptionURL(baseURL: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw WhisperASRError.invalidBaseURL }

        let stripped = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString: String
        if stripped.hasSuffix("/audio/transcriptions") {
            endpointString = stripped
        } else {
            endpointString = stripped + "/audio/transcriptions"
        }

        do {
            _ = try LLMRefiner.validatedEndpointURL(baseURL: stripped)
        } catch LLMRefinerError.insecureBaseURL {
            throw WhisperASRError.insecureBaseURL
        } catch {
            throw WhisperASRError.invalidBaseURL
        }

        guard let url = URL(string: endpointString) else {
            throw WhisperASRError.invalidBaseURL
        }
        return url
    }

    public func startRecording(language: RecognitionLanguage) throws -> UInt64 {
        let micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        guard micGranted else { throw WhisperASRError.microphoneNotAuthorized }

        let config = settings.asrConfiguration
        _ = try Self.validatedTranscriptionURL(baseURL: config.baseURL)
        guard !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WhisperASRError.missingAPIKey
        }
        guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WhisperASRError.missingModel
        }

        let sessionID: UInt64 = stateQueue.sync {
            currentSessionID &+= 1
            if currentSessionID == 0 { currentSessionID = 1 }
            sessionLanguages[currentSessionID] = language
            return currentSessionID
        }

        recorder.start(
            sessionID: sessionID,
            provisionalLanguage: language,
            onProvisionalText: { [weak self] text in
                self?.onPartialResult?(sessionID, text)
            },
            onAudioLevel: { [weak self] level in
                self?.onAudioLevel?(sessionID, level)
            },
            onError: { [weak self] error in
                self?.onError?(sessionID, error)
            }
        )

        return sessionID
    }

    public func stopRecording(sessionID: UInt64) async -> SpeechRecognitionOutcome {
        let rawSamples = await recorder.stop(sessionID: sessionID)
        let trimmedSamples = FastPCMAudioRecorder.trimSilence(samples: rawSamples)
        guard trimmedSamples.count >= Int(FastPCMAudioRecorder.targetSampleRate * 0.12) else {
            return SpeechRecognitionOutcome(text: "", isFinal: true, timedOut: false)
        }
        let samples = FastPCMAudioRecorder.enhanceSpeechForASR(samples: trimmedSamples)

        var filteredSamples = samples
        let voiceProfile = PersonalVoiceProfileStore.shared
        if voiceProfile.voiceprintFilterEnabled, let refPrint = voiceProfile.enrolledVoiceprint {
            let clauses = FastPCMAudioRecorder.splitByPauses(samples: samples)
            if clauses.count > 1 {
                let kept = SpeakerVoiceprintFilter.filterClauses(clauses, referenceVoiceprint: refPrint)
                filteredSamples = kept.flatMap { $0 }
            }
        }

        let wavData = FastPCMAudioRecorder.encodeWAV(
            samples: filteredSamples,
            sampleRate: Int(FastPCMAudioRecorder.targetSampleRate)
        )
        let config = settings.asrConfiguration
        let langCode = stateQueue.sync {
            sessionLanguages.removeValue(forKey: sessionID)?.whisperLanguageCode
        }

        do {
            let text = try await transcribeWAV(wavData: wavData, configuration: config, languageCode: langCode)
            if !text.isEmpty {
                let enrollSamples = filteredSamples
                DispatchQueue.global(qos: .utility).async {
                    PersonalVoiceProfileStore.shared.enrollVoiceprint(from: enrollSamples)
                }
            }
            return SpeechRecognitionOutcome(text: text, isFinal: true, timedOut: false)
        } catch {
            NSLog("VoiceInput Multilingual ASR failed: \(error.localizedDescription)")
            DispatchQueue.main.async { [weak self] in
                self?.onError?(sessionID, error)
            }
            return SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false)
        }
    }

    public func cancelRecording(sessionID: UInt64? = nil) {
        stateQueue.sync {
            if let expected = sessionID {
                sessionLanguages.removeValue(forKey: expected)
                if currentSessionID != expected { return }
            } else {
                sessionLanguages.removeAll()
            }
            currentSessionID &+= 1
            if currentSessionID == 0 { currentSessionID = 1 }
        }
        recorder.cancel(sessionID: sessionID)
    }

    public func testConnection(configuration: ASRConfiguration) async throws -> String {
        // Send a tiny 0.25s silent WAV to verify endpoint, auth, and model name
        let silentWAV = Self.encodeWAV(samples: Array(repeating: 0, count: 4000), sampleRate: 16_000)
        do {
            let text = try await transcribeWAV(wavData: silentWAV, configuration: configuration, languageCode: nil)
            return text.isEmpty ? "Endpoint reachable" : text
        } catch WhisperASRError.emptyResponse {
            return "Endpoint reachable & authenticated"
        }
    }

    public func transcribeWAV(
        wavData: Data,
        configuration: ASRConfiguration,
        languageCode: String? = nil
    ) async throws -> String {
        let apiKey = configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !apiKey.isEmpty else { throw WhisperASRError.missingAPIKey }
        guard !model.isEmpty else { throw WhisperASRError.missingModel }

        // Alibaba DashScope Qwen3-ASR uses OpenAI-compatible `/chat/completions` with `input_audio`
        if ASRProviderPreset.detect(from: configuration.baseURL) == .dashScope &&
            model.lowercased().hasPrefix("qwen") {
            return try await transcribeViaDashScopeChatAudio(
                wavData: wavData,
                baseURL: configuration.baseURL,
                apiKey: apiKey,
                model: model
            )
        }

        let url = try Self.validatedTranscriptionURL(baseURL: configuration.baseURL)
        let boundary = "VoiceInput-\(UUID().uuidString)"
        let body = Self.buildMultipartBody(
            wavData: wavData,
            model: model,
            boundary: boundary,
            languageCode: languageCode
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await session.data(for: request, delegate: redirectDelegate)
        guard let http = response as? HTTPURLResponse else {
            throw WhisperASRError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw WhisperASRError.httpError(statusCode: http.statusCode, message: msg)
        }

        let decoded = try JSONDecoder().decode(TranscriptionResponse.self, from: data)
        let text = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw WhisperASRError.emptyResponse
        }
        return text
    }

    private func transcribeViaDashScopeChatAudio(
        wavData: Data,
        baseURL: String,
        apiKey: String,
        model: String
    ) async throws -> String {
        let url: URL
        do {
            url = try LLMRefiner.validatedEndpointURL(baseURL: baseURL)
        } catch LLMRefinerError.insecureBaseURL {
            throw WhisperASRError.insecureBaseURL
        } catch {
            throw WhisperASRError.invalidBaseURL
        }

        let audioDataURI = "data:audio/wav;base64," + wavData.base64EncodedString()
        let payload: [String: Any] = [
            "model": model,
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "input_audio",
                            "input_audio": [
                                "data": audioDataURI,
                                "format": "wav"
                            ]
                        ]
                    ]
                ]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request, delegate: redirectDelegate)
        guard let http = response as? HTTPURLResponse else {
            throw WhisperASRError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw WhisperASRError.httpError(statusCode: http.statusCode, message: msg)
        }

        let decoded = try JSONDecoder().decode(DashScopeChatAudioResponse.self, from: data)
        let text = decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            throw WhisperASRError.emptyResponse
        }
        return text
    }

    /// Encodes mono 16-bit PCM samples into a standard RIFF WAVE file.
    public static func encodeWAV(samples: [Int16], sampleRate: Int = 16_000) -> Data {
        FastPCMAudioRecorder.encodeWAV(samples: samples, sampleRate: sampleRate)
    }

    public static func buildMultipartBody(
        wavData: Data,
        model: String,
        boundary: String,
        languageCode: String? = nil,
        prompt: String? = nil
    ) -> Data {
        var form = MultipartFormData(boundary: boundary)
        form.addField(name: "model", value: model)
        form.addField(name: "response_format", value: "json")
        if let lang = languageCode, !lang.isEmpty {
            form.addField(name: "language", value: lang)
        }
        if let prompt = prompt, !prompt.isEmpty {
            form.addField(name: "prompt", value: prompt)
        }
        form.addFile(name: "file", filename: "audio.wav", mimeType: "audio/wav", fileData: wavData)
        return form.finalize()
    }
}

private struct TranscriptionResponse: Decodable {
    let text: String
}

private struct DashScopeChatAudioResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }
        let message: Message
    }
    let choices: [Choice]
}
