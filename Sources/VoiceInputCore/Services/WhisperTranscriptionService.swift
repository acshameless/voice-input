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

/// Multilingual ASR service using OpenAI-compatible `/audio/transcriptions` (Groq Whisper,
/// OpenAI gpt-4o-transcribe/whisper-1, SiliconFlow SenseVoiceSmall, or local whisper.cpp server).
/// Records 16kHz mono 16-bit PCM WAV in memory while driving real-time RMS audio levels.
public final class WhisperTranscriptionService: SpeechRecognizing, @unchecked Sendable {
    public var onPartialResult: ((UInt64, String) -> Void)?
    public var onAudioLevel: ((UInt64, Double) -> Void)?
    public var onError: ((UInt64, Error) -> Void)?

    private let settings: AppSettings
    private let session: URLSession
    private let stateQueue = DispatchQueue(label: "com.voiceinput.whisper.state")

    private var audioEngine: AVAudioEngine?
    private var pcmSamples: [Int16] = []
    private var currentSessionID: UInt64 = 0
    private var isRecording = false

    private static let targetSampleRate: Double = 16_000

    public init(settings: AppSettings = .shared, session: URLSession? = nil) {
        self.settings = settings
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: config)
        }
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

        // Reuse the same HTTPS / loopback policy as LLMRefiner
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
        _ = language // Multilingual Whisper/SenseVoice auto-detects mixed languages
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
            cleanupLocked()
            currentSessionID &+= 1
            if currentSessionID == 0 { currentSessionID = 1 }
            pcmSamples.removeAll(keepingCapacity: true)
            isRecording = false
            return currentSessionID
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw WhisperASRError.audioEngineFailed("Audio input device format is invalid.")
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw WhisperASRError.audioEngineFailed("Unable to initialize 16kHz PCM converter.")
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self else { return }

            let level = SpeechRecognizerService.normalizedRMSLevel(from: buffer)
            DispatchQueue.main.async {
                guard self.isActiveSession(sessionID) else { return }
                self.onAudioLevel?(sessionID, level)
            }

            let ratio = Self.targetSampleRate / inputFormat.sampleRate
            let outCapacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
                return
            }

            var consumed = false
            var convError: NSError?
            let status = converter.convert(to: converted, error: &convError) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, convError == nil,
                  let int16Data = converted.int16ChannelData?[0] else {
                return
            }

            let count = Int(converted.frameLength)
            if count > 0 {
                let slice = UnsafeBufferPointer(start: int16Data, count: count)
                self.stateQueue.async {
                    guard self.currentSessionID == sessionID, self.isRecording else { return }
                    self.pcmSamples.append(contentsOf: slice)
                }
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            throw WhisperASRError.audioEngineFailed(error.localizedDescription)
        }

        stateQueue.sync {
            guard self.currentSessionID == sessionID else {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
                return
            }
            self.audioEngine = engine
            self.isRecording = true
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isActiveSession(sessionID) else { return }
            self.onPartialResult?(sessionID, "Recording (Multilingual)…")
        }

        return sessionID
    }

    public func stopRecording(sessionID: UInt64) async -> SpeechRecognitionOutcome {
        let samples: [Int16] = stateQueue.sync {
            guard currentSessionID == sessionID, isRecording else {
                return []
            }
            isRecording = false
            if let engine = audioEngine {
                engine.inputNode.removeTap(onBus: 0)
                if engine.isRunning {
                    engine.stop()
                }
            }
            audioEngine = nil
            let captured = pcmSamples
            pcmSamples.removeAll(keepingCapacity: false)
            return captured
        }

        // Ignore ultra-short accidental taps (< 0.15s of audio)
        guard samples.count >= Int(Self.targetSampleRate * 0.15) else {
            return SpeechRecognitionOutcome(text: "", isFinal: true, timedOut: false)
        }

        let wavData = Self.encodeWAV(samples: samples, sampleRate: Int(Self.targetSampleRate))
        let config = settings.asrConfiguration

        do {
            let text = try await transcribeWAV(wavData: wavData, configuration: config)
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
            if let expected = sessionID, currentSessionID != expected {
                return
            }
            currentSessionID &+= 1
            if currentSessionID == 0 { currentSessionID = 1 }
            cleanupLocked()
        }
    }

    private func isActiveSession(_ sessionID: UInt64) -> Bool {
        stateQueue.sync {
            currentSessionID == sessionID && isRecording
        }
    }

    private func cleanupLocked() {
        isRecording = false
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }
        }
        audioEngine = nil
        pcmSamples.removeAll(keepingCapacity: false)
    }

    public func transcribeWAV(wavData: Data, configuration: ASRConfiguration) async throws -> String {
        let url = try Self.validatedTranscriptionURL(baseURL: configuration.baseURL)
        let apiKey = configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !apiKey.isEmpty else { throw WhisperASRError.missingAPIKey }
        guard !model.isEmpty else { throw WhisperASRError.missingModel }

        let boundary = "VoiceInput-\(UUID().uuidString)"
        let body = Self.buildMultipartBody(
            wavData: wavData,
            model: model,
            boundary: boundary
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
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

    /// Encodes mono 16-bit PCM samples into a standard RIFF WAVE file.
    public static func encodeWAV(samples: [Int16], sampleRate: Int = 16_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate * Int(numChannels) * Int(bitsPerSample) / 8)
        let blockAlign = UInt16(numChannels * bitsPerSample / 8)
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
        let riffSize = UInt32(36) + dataSize

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        data.appendLittleEndian(riffSize)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        data.appendLittleEndian(UInt32(16))               // PCM subchunk size
        data.appendLittleEndian(UInt16(1))                // PCM format = 1
        data.appendLittleEndian(numChannels)
        data.appendLittleEndian(UInt32(sampleRate))
        data.appendLittleEndian(byteRate)
        data.appendLittleEndian(blockAlign)
        data.appendLittleEndian(bitsPerSample)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        data.appendLittleEndian(dataSize)

        samples.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                data.append(UnsafeBufferPointer(
                    start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self),
                    count: Int(dataSize)
                ))
            }
        }
        return data
    }

    public static func buildMultipartBody(wavData: Data, model: String, boundary: String) -> Data {
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        appendField("model", model)
        appendField("response_format", "json")

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wavData)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }
}

private struct TranscriptionResponse: Decodable {
    let text: String
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
