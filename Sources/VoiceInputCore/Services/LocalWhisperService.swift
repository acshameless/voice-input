import AVFoundation
import Foundation

public enum LocalWhisperError: LocalizedError, Equatable {
    case microphoneNotAuthorized
    case runtimeNotInstalled
    case modelNotDownloaded(String)
    case transcriptionFailed(String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .microphoneNotAuthorized:
            return "Microphone permission is not granted."
        case .runtimeNotInstalled:
            return "Local Whisper runtime not installed. Open Settings → Speech Engine to install."
        case .modelNotDownloaded(let name):
            return "Local model '\(name)' is not downloaded yet."
        case .transcriptionFailed(let msg):
            return "Local Whisper failed: \(msg)"
        case .emptyResponse:
            return "No speech detected."
        }
    }
}

/// On-device offline multilingual ASR powered by `whisper.cpp` (Apple Silicon Metal accelerated).
/// Keeps a resident `whisper-server` bound strictly to `127.0.0.1` so the GGML model stays warm in
/// GPU memory (~0.2s latency per dictation), with automatic fallback to `whisper-cli`.
public final class LocalWhisperService: SpeechRecognizing, @unchecked Sendable {
    public var onPartialResult: ((UInt64, String) -> Void)?
    public var onAudioLevel: ((UInt64, Double) -> Void)?
    public var onError: ((UInt64, Error) -> Void)?

    private let settings: AppSettings
    private let modelManager: LocalASRModelManager
    private let recorder: FastPCMAudioRecorder
    private let session: URLSession
    private let stateQueue = DispatchQueue(label: "com.voiceinput.localwhisper.state")
    private let serverQueue = DispatchQueue(label: "com.voiceinput.localwhisper.server", qos: .utility)

    private var currentSessionID: UInt64 = 0
    private var sessionLanguage: RecognitionLanguage = .auto
    private var serverProcess: Process?
    private var serverModelPath: String?
    private var serverPort: Int = 18181
    private var idleUnloadWorkItem: DispatchWorkItem?
    private static let idleUnloadSeconds: TimeInterval = 300 // Auto-sleep after 5 min idle to free ~700MB RAM

    public init(
        settings: AppSettings = .shared,
        modelManager: LocalASRModelManager = .shared,
        recorder: FastPCMAudioRecorder = FastPCMAudioRecorder(),
        session: URLSession? = nil
    ) {
        self.settings = settings
        self.modelManager = modelManager
        self.recorder = recorder
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 45
            self.session = URLSession(configuration: config)
        }
    }

    deinit {
        shutdownServer()
    }

    public func prewarm() {
        recorder.prewarm()
        guard settings.asrEngine == .localWhisper,
              let modelURL = modelManager.installedModelURL(id: settings.localWhisperModelID) else {
            return
        }
        ensureServerRunning(modelPath: modelURL.path)
    }

    public func shutdownServer() {
        serverQueue.sync {
            terminateServerLocked()
        }
    }

    public func startRecording(language: RecognitionLanguage) throws -> UInt64 {
        let micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        guard micGranted else { throw LocalWhisperError.microphoneNotAuthorized }

        guard LocalASRModelManager.isRuntimeAvailable else {
            throw LocalWhisperError.runtimeNotInstalled
        }

        let model = LocalWhisperModel.find(id: settings.localWhisperModelID)
        guard let modelURL = modelManager.installedModelURL(id: model.id) else {
            throw LocalWhisperError.modelNotDownloaded(model.displayName)
        }

        // Ensure warm resident server is booting/running in background
        ensureServerRunning(modelPath: modelURL.path)

        let sessionID: UInt64 = stateQueue.sync {
            currentSessionID &+= 1
            if currentSessionID == 0 { currentSessionID = 1 }
            sessionLanguage = language
            return currentSessionID
        }

        recorder.start(
            sessionID: sessionID,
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
        let samples = FastPCMAudioRecorder.trimSilence(samples: rawSamples)
        guard samples.count >= Int(FastPCMAudioRecorder.targetSampleRate * 0.12) else {
            return SpeechRecognitionOutcome(text: "", isFinal: true, timedOut: false)
        }

        let model = LocalWhisperModel.find(id: settings.localWhisperModelID)
        guard let modelURL = modelManager.installedModelURL(id: model.id) else {
            DispatchQueue.main.async { [weak self] in
                self?.onError?(sessionID, LocalWhisperError.modelNotDownloaded(model.displayName))
            }
            return SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false)
        }

        let wavData = FastPCMAudioRecorder.encodeWAV(
            samples: samples,
            sampleRate: Int(FastPCMAudioRecorder.targetSampleRate)
        )
        let durationSeconds = Double(samples.count) / FastPCMAudioRecorder.targetSampleRate
        let langCode = stateQueue.sync { sessionLanguage.whisperLanguageCode } ?? "auto"

        do {
            // Fast path: resident Metal-warm whisper-server with -ac 512 (covers up to ~9.5s at ~6x faster speed!)
            if durationSeconds <= 9.5,
               let text = try? await transcribeViaResidentServer(wavData: wavData, languageCode: langCode) {
                return SpeechRecognitionOutcome(text: text, isFinal: true, timedOut: false)
            }
            // Long clips (>9.5s) or server boot fallback: direct whisper-cli with full context
            let text = try await transcribeViaCLI(
                wavData: wavData,
                modelPath: modelURL.path,
                languageCode: langCode,
                audioCtx: durationSeconds <= 9.5 ? 512 : 0
            )
            return SpeechRecognitionOutcome(text: text, isFinal: true, timedOut: false)
        } catch {
            NSLog("VoiceInput Local Whisper failed: \(error.localizedDescription)")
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
        }
        recorder.cancel(sessionID: sessionID)
    }

    // MARK: - Resident whisper-server

    private func ensureServerRunning(modelPath: String) {
        guard let serverBin = LocalASRModelManager.findWhisperServerBinary() else { return }
        serverQueue.async { [weak self] in
            guard let self = self else { return }
            self.scheduleIdleUnloadLocked()
            if let proc = self.serverProcess, proc.isRunning, self.serverModelPath == modelPath {
                return
            }
            self.terminateServerLocked()

            let port = Int.random(in: 18100...18900)
            let proc = Process()
            proc.executableURL = serverBin
            // Cap CPU threads conservatively (2-4) so background transcription never spikes fans or starves apps
            let threads = min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
            proc.arguments = [
                "-m", modelPath,
                "-l", "auto",
                "--host", "127.0.0.1",
                "--port", String(port),
                "-t", String(threads),
                "--flash-attn",
                "-ac", "512",
                "-bo", "1",
                "-bs", "1",
                "-nf",
                "-nt",
                "-mc", "0",
                "-sns"
            ]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice

            do {
                try proc.run()
                self.serverProcess = proc
                self.serverModelPath = modelPath
                self.serverPort = port
                NSLog("VoiceInput: Started resident whisper-server on 127.0.0.1:\(port) (threads=\(threads))")
            } catch {
                NSLog("VoiceInput: Failed to start whisper-server: \(error.localizedDescription)")
            }
        }
    }

    private func scheduleIdleUnloadLocked() {
        idleUnloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            NSLog("VoiceInput: Auto-sleeping whisper-server after 5 min idle to reclaim RAM.")
            self.terminateServerLocked()
        }
        idleUnloadWorkItem = item
        serverQueue.asyncAfter(deadline: .now() + Self.idleUnloadSeconds, execute: item)
    }

    private func terminateServerLocked() {
        idleUnloadWorkItem?.cancel()
        idleUnloadWorkItem = nil
        if let proc = serverProcess, proc.isRunning {
            proc.terminate()
        }
        serverProcess = nil
        serverModelPath = nil
    }

    private func transcribeViaResidentServer(wavData: Data, languageCode: String) async throws -> String {
        let port: Int? = serverQueue.sync {
            guard let proc = serverProcess, proc.isRunning else { return nil }
            return serverPort
        }
        guard let port = port,
              let url = URL(string: "http://127.0.0.1:\(port)/inference") else {
            throw LocalWhisperError.runtimeNotInstalled
        }

        var form = MultipartFormData()
        form.addField(name: "response_format", value: "json")
        form.addField(name: "temperature", value: "0.0")
        form.addField(name: "temperature_inc", value: "0.0")
        form.addField(name: "translate", value: "false")
        form.addField(name: "language", value: languageCode)
        // Never pass an English-containing prompt during `auto` language detection.
        if languageCode == "zh" {
            let vocab = (settings.customVocabularyTerms + PersonalVoiceProfileStore.shared.topLearnedTerms(limit: 12))
                .joined(separator: "、")
            let prompt = vocab.isEmpty
                ? "以下是普通话语音输入，请输出简体中文并保留标点符号。"
                : "以下是普通话语音输入，常用词：\(vocab)。"
            form.addField(name: "prompt", value: prompt)
        }
        form.addFile(name: "file", filename: "audio.wav", mimeType: "audio/wav", fileData: wavData)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(form.boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.finalize()

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw LocalWhisperError.transcriptionFailed("Resident server unavailable")
        }

        let decoded = try JSONDecoder().decode(LocalWhisperJSONResponse.self, from: data)
        let cleaned = Self.cleanTranscript(decoded.text)
        guard !cleaned.isEmpty else {
            throw LocalWhisperError.emptyResponse
        }
        return cleaned
    }

    private func transcribeViaCLI(wavData: Data, modelPath: String, languageCode: String, audioCtx: Int) async throws -> String {
        guard let cliBin = LocalASRModelManager.findWhisperCLIBinary() else {
            throw LocalWhisperError.runtimeNotInstalled
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("voiceinput-\(UUID().uuidString).wav")
                defer { try? FileManager.default.removeItem(at: tempURL) }

                do {
                    try wavData.write(to: tempURL, options: .atomic)
                } catch {
                    continuation.resume(throwing: LocalWhisperError.transcriptionFailed(error.localizedDescription))
                    return
                }

                let proc = Process()
                proc.executableURL = cliBin
                let threads = min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
                var args = [
                    "-m", modelPath,
                    "-f", tempURL.path,
                    "-l", languageCode,
                    "-t", String(threads),
                    "--flash-attn",
                    "-ac", String(audioCtx),
                    "-bo", "1",
                    "-bs", "1",
                    "-nf",
                    "-mc", "0",
                    "-sns",
                    "--no-timestamps",
                    "-nt",
                    "-np"
                ]
                if languageCode == "zh" {
                    args.append(contentsOf: ["--prompt", "以下是普通话语音输入，请输出简体中文并保留标点符号。"])
                }
                proc.arguments = args
                let stdout = Pipe()
                let stderr = Pipe()
                proc.standardOutput = stdout
                proc.standardError = stderr

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let outData = stdout.fileHandleForReading.readDataToEndOfFile()
                    let raw = String(data: outData, encoding: .utf8) ?? ""
                    let cleaned = Self.cleanTranscript(raw)
                    if proc.terminationStatus == 0 && !cleaned.isEmpty {
                        continuation.resume(returning: cleaned)
                    } else if cleaned.isEmpty && proc.terminationStatus == 0 {
                        continuation.resume(throwing: LocalWhisperError.emptyResponse)
                    } else {
                        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                        let errText = String(data: errData, encoding: .utf8) ?? "Exit \(proc.terminationStatus)"
                        continuation.resume(throwing: LocalWhisperError.transcriptionFailed(String(errText.suffix(160))))
                    }
                } catch {
                    continuation.resume(throwing: LocalWhisperError.transcriptionFailed(error.localizedDescription))
                }
            }
        }
    }

    public static func cleanTranscript(_ raw: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: "[BLANK_AUDIO]", with: "")
            .replacingOccurrences(of: "(blank audio)", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed
    }
}

private struct LocalWhisperJSONResponse: Decodable {
    let text: String
}
