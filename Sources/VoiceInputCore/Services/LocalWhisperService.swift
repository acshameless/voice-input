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
    private var sessionLanguages: [UInt64: RecognitionLanguage] = [:]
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
            config.urlCache = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.waitsForConnectivity = false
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

        let model = LocalWhisperModel.find(id: settings.localWhisperModelID)
        guard let modelURL = modelManager.installedModelURL(id: model.id) else {
            DispatchQueue.main.async { [weak self] in
                self?.onError?(sessionID, LocalWhisperError.modelNotDownloaded(model.displayName))
            }
            return SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false)
        }

        let langCode = stateQueue.sync {
            sessionLanguages.removeValue(forKey: sessionID)?.whisperLanguageCode
        } ?? "auto"

        let voiceProfile = PersonalVoiceProfileStore.shared
        let enrolledPrint = voiceProfile.voiceprintFilterEnabled ? voiceProfile.enrolledVoiceprint : nil

        // Split at natural pauses (>=280ms) for independent per-clause language detection (Auto-Detect)
        // AND/OR on-device speaker voiceprint filtering to drop interrupting background speakers.
        var clauses: [[Int16]] = (langCode == "auto" || enrolledPrint != nil)
            ? FastPCMAudioRecorder.splitByPauses(samples: samples)
            : [samples]

        if let refPrint = enrolledPrint, clauses.count > 1 {
            clauses = SpeakerVoiceprintFilter.filterClauses(clauses, referenceVoiceprint: refPrint)
        }

        do {
            // Dispatch multi-clause transcription in parallel (preserving exact clause order)
            // so 2-5 clause mixed-language sentences finish in ~1x single-clause latency!
            let orderedParts: [String]
            if clauses.count == 1 {
                let wavData = FastPCMAudioRecorder.encodeWAV(
                    samples: clauses[0],
                    sampleRate: Int(FastPCMAudioRecorder.targetSampleRate)
                )
                let piece: String
                if let text = try? await transcribeViaResidentServer(wavData: wavData, languageCode: langCode) {
                    piece = text
                } else {
                    piece = try await transcribeViaCLI(
                        wavData: wavData,
                        modelPath: modelURL.path,
                        languageCode: langCode
                    )
                }
                let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                orderedParts = trimmed.isEmpty ? [] : [trimmed]
            } else {
                orderedParts = try await withThrowingTaskGroup(of: (Int, String).self) { group in
                    for (idx, clause) in clauses.enumerated() {
                        group.addTask { [self] in
                            let wavData = FastPCMAudioRecorder.encodeWAV(
                                samples: clause,
                                sampleRate: Int(FastPCMAudioRecorder.targetSampleRate)
                            )
                            let piece: String
                            if let text = try? await self.transcribeViaResidentServer(wavData: wavData, languageCode: langCode) {
                                piece = text
                            } else {
                                piece = try await self.transcribeViaCLI(
                                    wavData: wavData,
                                    modelPath: modelURL.path,
                                    languageCode: langCode
                                )
                            }
                            return (idx, piece.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    }
                    var indexed: [(Int, String)] = []
                    for try await item in group {
                        if !item.1.isEmpty { indexed.append(item) }
                    }
                    return indexed.sorted { $0.0 < $1.0 }.map(\.1)
                }
            }

            let combined = orderedParts.joined(separator: " ")
            if !combined.isEmpty {
                let enrollSamples = clauses.count == 1 ? clauses[0] : clauses.flatMap { $0 }
                DispatchQueue.global(qos: .utility).async {
                    PersonalVoiceProfileStore.shared.enrollVoiceprint(from: enrollSamples)
                }
            }
            return SpeechRecognitionOutcome(text: combined, isFinal: true, timedOut: false)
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
                "-bo", "1",
                "-bs", "1",
                "-nf",
                "-nt",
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

        // Wait briefly for a freshly started whisper-server to finish loading its weights
        // so we don't spawn a redundant second 547 MB whisper-cli process during cold warmup.
        if let healthURL = URL(string: "http://127.0.0.1:\(port)/health") {
            for _ in 0..<8 {
                var probe = URLRequest(url: healthURL)
                probe.timeoutInterval = 0.25
                if let (_, resp) = try? await session.data(for: probe),
                   let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode) {
                    break
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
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

    private func transcribeViaCLI(wavData: Data, modelPath: String, languageCode: String) async throws -> String {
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
                    "-bo", "1",
                    "-bs", "1",
                    "-nf",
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
                    // Drain stdout and stderr concurrently BEFORE waitUntilExit() to prevent OS pipe deadlock
                    var outData = Data()
                    var errData = Data()
                    let ioGroup = DispatchGroup()
                    ioGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        outData = stdout.fileHandleForReading.readDataToEndOfFile()
                        ioGroup.leave()
                    }
                    ioGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        errData = stderr.fileHandleForReading.readDataToEndOfFile()
                        ioGroup.leave()
                    }
                    ioGroup.wait()
                    proc.waitUntilExit()

                    let raw = String(data: outData, encoding: .utf8) ?? ""
                    let cleaned = Self.cleanTranscript(raw)
                    if proc.terminationStatus == 0 && !cleaned.isEmpty {
                        continuation.resume(returning: cleaned)
                    } else if cleaned.isEmpty && proc.terminationStatus == 0 {
                        continuation.resume(throwing: LocalWhisperError.emptyResponse)
                    } else {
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
        let stripped = raw
            .replacingOccurrences(of: "[BLANK_AUDIO]", with: "")
            .replacingOccurrences(of: "(blank audio)", with: "")
            .replacingOccurrences(of: "[MUSIC]", with: "")
            .replacingOccurrences(of: "[APPLAUSE]", with: "")
            .replacingOccurrences(of: "[SILENCE]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Drop well-known Whisper silence-hallucination phantom subtitles
        let phantomHallucinations: Set<String> = [
            "Thank you.", "Thanks for watching!", "Thanks for watching.",
            "ご視聴ありがとうございました。", "ご視聴ありがとうございました",
            "请不吝点赞 订阅 转发 打赏支持明镜与点点栏目",
            "字幕由 Amara.org 社群提供", "由 Amara.org 社群提供的字幕",
            "謝謝觀看", "谢谢观看", "Subtitles by the Amara.org community"
        ]
        if phantomHallucinations.contains(stripped) {
            return ""
        }
        return stripped
    }
}

private struct LocalWhisperJSONResponse: Decodable {
    let text: String
}
