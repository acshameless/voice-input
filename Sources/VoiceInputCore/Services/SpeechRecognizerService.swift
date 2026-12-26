import AVFoundation
import Foundation
import Speech

public enum SpeechServiceError: LocalizedError {
    case recognizerUnavailable(Locale)
    case speechNotAuthorized
    case microphoneNotAuthorized
    case audioEngineFailed(Error)

    public var errorDescription: String? {
        switch self {
        case .recognizerUnavailable(let locale):
            return "Speech recognizer is unavailable for \(locale.identifier)."
        case .speechNotAuthorized:
            return "Speech Recognition permission is not granted."
        case .microphoneNotAuthorized:
            return "Microphone permission is not granted."
        case .audioEngineFailed(let error):
            return "Audio engine failed: \(error.localizedDescription)"
        }
    }
}

public struct SpeechRecognitionOutcome: Equatable, Sendable {
    public let text: String
    public let isFinal: Bool
    public let timedOut: Bool

    public init(text: String, isFinal: Bool, timedOut: Bool) {
        self.text = text
        self.isFinal = isFinal
        self.timedOut = timedOut
    }
}

public enum PermissionState: Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
}

public protocol SpeechRecognizing: AnyObject {
    var onPartialResult: ((UInt64, String) -> Void)? { get set }
    var onAudioLevel: ((UInt64, Double) -> Void)? { get set }
    var onError: ((UInt64, Error) -> Void)? { get set }

    func startRecording(language: RecognitionLanguage) throws -> UInt64
    func stopRecording(sessionID: UInt64) async -> SpeechRecognitionOutcome
    func cancelRecording(sessionID: UInt64?)
}

public final class SpeechRecognizerService: SpeechRecognizing {
    public var onPartialResult: ((UInt64, String) -> Void)?
    public var onAudioLevel: ((UInt64, Double) -> Void)?
    public var onError: ((UInt64, Error) -> Void)?

    private let stateQueue = DispatchQueue(label: "com.voiceinput.speech.state")
    private let audioQueue = DispatchQueue(label: "com.voiceinput.speech.audio", qos: .userInteractive)
    private var reusableEngine: AVAudioEngine?
    private var recognizerCache: [String: SFSpeechRecognizer] = [:]
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?

    private var currentSessionID: UInt64 = 0
    private var latestTranscript: String = ""
    private var isRecording = false
    private var latchedTerminalOutcome: SpeechRecognitionOutcome?
    private var finalResultContinuation: CheckedContinuation<SpeechRecognitionOutcome, Never>?
    private var finalTimeoutWorkItem: DispatchWorkItem?

    private let finalResultTimeoutSeconds: TimeInterval

    public init(finalResultTimeoutSeconds: TimeInterval = 2.0) {
        self.finalResultTimeoutSeconds = finalResultTimeoutSeconds
    }

    /// Pre-warms the speech recognizer for the active locale and prepares the audio graph
    /// in the background (without starting microphone capture) so key-down is instant.
    public func prewarm(language: RecognitionLanguage) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            let key = language.locale.identifier
            let needsRecognizer: Bool = self.stateQueue.sync {
                self.recognizerCache[key] == nil
            }
            if needsRecognizer, let rec = SFSpeechRecognizer(locale: language.locale) {
                self.stateQueue.sync {
                    self.recognizerCache[key] = rec
                }
            }
            if self.reusableEngine == nil {
                let engine = AVAudioEngine()
                _ = engine.inputNode.outputFormat(forBus: 0)
                engine.prepare()
                self.reusableEngine = engine
            }
        }
    }

    public static func currentPermissionStates() -> (microphone: PermissionState, speech: PermissionState) {
        let mic: PermissionState
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: mic = .authorized
        case .notDetermined: mic = .notDetermined
        default: mic = .denied
        }

        let speech: PermissionState
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = .authorized
        case .notDetermined: speech = .notDetermined
        default: speech = .denied
        }

        return (mic, speech)
    }

    public static func requestPermissions() async -> (microphone: Bool, speech: Bool) {
        let micGranted: Bool = await withCheckedContinuation { continuation in
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized:
                continuation.resume(returning: true)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            default:
                continuation.resume(returning: false)
            }
        }

        let speechGranted: Bool = await withCheckedContinuation { continuation in
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized:
                continuation.resume(returning: true)
            case .notDetermined:
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            default:
                continuation.resume(returning: false)
            }
        }

        return (micGranted, speechGranted)
    }

    public static func currentPermissions() -> (microphone: Bool, speech: Bool) {
        let states = currentPermissionStates()
        return (states.microphone == .authorized, states.speech == .authorized)
    }

    public func startRecording(language: RecognitionLanguage) throws -> UInt64 {
        let perms = Self.currentPermissions()
        guard perms.microphone else { throw SpeechServiceError.microphoneNotAuthorized }
        guard perms.speech else { throw SpeechServiceError.speechNotAuthorized }

        let localeKey = language.locale.identifier
        let cachedRecognizer: SFSpeechRecognizer? = stateQueue.sync { recognizerCache[localeKey] }
        let recognizer: SFSpeechRecognizer
        if let cached = cachedRecognizer {
            recognizer = cached
        } else if let created = SFSpeechRecognizer(locale: language.locale) {
            stateQueue.sync { recognizerCache[localeKey] = created }
            recognizer = created
        } else {
            throw SpeechServiceError.recognizerUnavailable(language.locale)
        }
        guard recognizer.isAvailable else {
            throw SpeechServiceError.recognizerUnavailable(language.locale)
        }

        let (sessionID, staleContinuation): (UInt64, CheckedContinuation<SpeechRecognitionOutcome, Never>?) = stateQueue.sync {
            let cont = cleanupLocked(cancelPendingContinuation: true)
            currentSessionID &+= 1
            if currentSessionID == 0 { currentSessionID = 1 }
            latestTranscript = ""
            latchedTerminalOutcome = nil
            isRecording = true
            speechRecognizer = recognizer
            return (currentSessionID, cont)
        }
        staleContinuation?.resume(returning: SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false))

        // Start CoreAudio + recognition task on high-priority audioQueue so MainActor & HUD never block!
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            let stillActive: Bool = self.stateQueue.sync {
                self.currentSessionID == sessionID && self.isRecording
            }
            guard stillActive else { return }

            let engine = self.reusableEngine ?? AVAudioEngine()
            self.reusableEngine = engine
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            request.taskHint = .dictation
            request.contextualStrings = [
                "Python", "JSON", "Git", "GitHub", "Docker", "API", "LLM", "macOS", "iOS",
                "Swift", "SwiftUI", "AppKit", "React", "TypeScript", "JavaScript", "Node",
                "Claude", "Gemini", "DeepSeek", "OpenAI", "Whisper", "Ollama", "Cloudflare",
                "Markdown", "VoiceInput", "Qwen3", "SenseVoice", "ModelScope"
            ] + AppSettings.shared.customVocabularyTerms + PersonalVoiceProfileStore.shared.topLearnedTerms(limit: 20)

            let inputNode = engine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
                self.reusableEngine = nil
                let err = SpeechServiceError.audioEngineFailed(
                    NSError(domain: "VoiceInput.Audio", code: -1, userInfo: [
                        NSLocalizedDescriptionKey: "Audio input device format is invalid (0 Hz or 0 channels)."
                    ])
                )
                DispatchQueue.main.async { self.onError?(sessionID, err) }
                return
            }

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
                request.append(buffer)
                let level = Self.normalizedRMSLevel(from: buffer)
                DispatchQueue.main.async {
                    guard let self = self, self.isActiveSession(sessionID) else { return }
                    self.onAudioLevel?(sessionID, level)
                }
            }

            engine.prepare()
            do {
                try engine.start()
            } catch {
                inputNode.removeTap(onBus: 0)
                engine.stop()
                request.endAudio()
                self.reusableEngine = nil
                DispatchQueue.main.async {
                    self.onError?(sessionID, SpeechServiceError.audioEngineFailed(error))
                }
                return
            }

            let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                guard let self = self else { return }

                if let result = result {
                    let text = result.bestTranscription.formattedString
                    let isFinal = result.isFinal

                    let (isCurrent, contToResume, outcome): (Bool, CheckedContinuation<SpeechRecognitionOutcome, Never>?, SpeechRecognitionOutcome?) = self.stateQueue.sync {
                        guard self.currentSessionID == sessionID else {
                            return (false, nil, nil)
                        }
                        self.latestTranscript = text
                        if isFinal {
                            let finalOutcome = SpeechRecognitionOutcome(
                                text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                isFinal: true,
                                timedOut: false
                            )
                            let cont = self.deliverOrLatchTerminalLocked(outcome: finalOutcome)
                            return (true, cont, finalOutcome)
                        }
                        return (true, nil, nil)
                    }

                    guard isCurrent else { return }

                    DispatchQueue.main.async {
                        guard self.isActiveSession(sessionID) else { return }
                        self.onPartialResult?(sessionID, text)
                    }

                    if let cont = contToResume, let outcome = outcome {
                        cont.resume(returning: outcome)
                    }
                }

                if let error = error {
                    let (shouldNotifyError, contToResume, outcome): (Bool, CheckedContinuation<SpeechRecognitionOutcome, Never>?, SpeechRecognitionOutcome?) = self.stateQueue.sync {
                        guard self.currentSessionID == sessionID else {
                            return (false, nil, nil)
                        }
                        let fallbackOutcome = SpeechRecognitionOutcome(
                            text: self.latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines),
                            isFinal: false,
                            timedOut: false
                        )
                        if self.isRecording {
                            _ = self.cleanupLocked(cancelPendingContinuation: false)
                            self.latchedTerminalOutcome = fallbackOutcome
                            return (true, nil, nil)
                        } else {
                            let cont = self.deliverOrLatchTerminalLocked(outcome: fallbackOutcome)
                            return (false, cont, fallbackOutcome)
                        }
                    }

                    if let cont = contToResume, let outcome = outcome {
                        cont.resume(returning: outcome)
                    } else if shouldNotifyError {
                        DispatchQueue.main.async {
                            self.onError?(sessionID, error)
                        }
                    }
                }
            }

            self.stateQueue.sync {
                guard self.currentSessionID == sessionID, self.isRecording else {
                    engine.inputNode.removeTap(onBus: 0)
                    engine.stop()
                    engine.prepare()
                    request.endAudio()
                    task.cancel()
                    return
                }
                self.audioEngine = engine
                self.recognitionRequest = request
                self.recognitionTask = task
            }
        }

        return sessionID
    }

    public func stopRecording(sessionID: UInt64) async -> SpeechRecognitionOutcome {
        // Drain any pending audioQueue start without blocking the cooperative thread pool
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            audioQueue.async {
                cont.resume()
            }
        }

        let earlyOutcome: SpeechRecognitionOutcome? = stateQueue.sync {
            guard currentSessionID == sessionID else {
                return SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false)
            }
            if let latched = latchedTerminalOutcome {
                latchedTerminalOutcome = nil
                _ = cleanupLocked(cancelPendingContinuation: false)
                return latched
            }
            guard isRecording else {
                return SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false)
            }
            isRecording = false
            if let engine = audioEngine {
                engine.inputNode.removeTap(onBus: 0)
                if engine.isRunning {
                    engine.stop()
                }
                engine.prepare()
            }
            recognitionRequest?.endAudio()
            if recognitionTask == nil {
                return SpeechRecognitionOutcome(
                    text: latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines),
                    isFinal: false,
                    timedOut: false
                )
            }
            return nil
        }

        if let early = earlyOutcome {
            return early
        }

        let timeoutSeconds = finalResultTimeoutSeconds
        let outcome: SpeechRecognitionOutcome = await withCheckedContinuation { continuation in
            var immediateOutcome: SpeechRecognitionOutcome?

            stateQueue.sync {
                guard self.currentSessionID == sessionID else {
                    immediateOutcome = SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false)
                    return
                }
                // Check again in case final/error arrived between endAudio() and continuation registration
                if let latched = self.latchedTerminalOutcome {
                    self.latchedTerminalOutcome = nil
                    immediateOutcome = latched
                    return
                }
                guard self.recognitionTask != nil else {
                    immediateOutcome = SpeechRecognitionOutcome(
                        text: self.latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines),
                        isFinal: false,
                        timedOut: false
                    )
                    return
                }

                self.finalResultContinuation = continuation
                let timeoutItem = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    let (contToResume, fallbackText): (CheckedContinuation<SpeechRecognitionOutcome, Never>?, String) = self.stateQueue.sync {
                        guard self.currentSessionID == sessionID,
                              let cont = self.finalResultContinuation else {
                            return (nil, "")
                        }
                        self.finalResultContinuation = nil
                        self.finalTimeoutWorkItem = nil
                        return (cont, self.latestTranscript)
                    }
                    contToResume?.resume(returning: SpeechRecognitionOutcome(
                        text: fallbackText.trimmingCharacters(in: .whitespacesAndNewlines),
                        isFinal: false,
                        timedOut: true
                    ))
                }
                self.finalTimeoutWorkItem = timeoutItem
                DispatchQueue.global(qos: .userInitiated).asyncAfter(
                    deadline: .now() + timeoutSeconds,
                    execute: timeoutItem
                )
            }

            if let immediate = immediateOutcome {
                continuation.resume(returning: immediate)
            }
        }

        // Only clean up if this session is still the active generation
        stateQueue.sync {
            guard self.currentSessionID == sessionID else { return }
            _ = cleanupLocked(cancelPendingContinuation: false)
        }

        return outcome
    }

    public func cancelRecording(sessionID: UInt64? = nil) {
        let contToResume: CheckedContinuation<SpeechRecognitionOutcome, Never>? = stateQueue.sync {
            if let expected = sessionID, currentSessionID != expected {
                return nil
            }
            currentSessionID &+= 1
            if currentSessionID == 0 { currentSessionID = 1 }
            return cleanupLocked(cancelPendingContinuation: true)
        }
        contToResume?.resume(returning: SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false))
    }

    /// Single terminal-claim primitive (must be called on `stateQueue`).
    /// If a continuation is already waiting, claims and returns it; otherwise latches the outcome
    /// so `stopRecording` consumes it immediately without waiting for timeout.
    private func deliverOrLatchTerminalLocked(
        outcome: SpeechRecognitionOutcome
    ) -> CheckedContinuation<SpeechRecognitionOutcome, Never>? {
        if let cont = finalResultContinuation {
            finalResultContinuation = nil
            finalTimeoutWorkItem?.cancel()
            finalTimeoutWorkItem = nil
            latchedTerminalOutcome = nil
            return cont
        }
        if latchedTerminalOutcome == nil {
            latchedTerminalOutcome = outcome
        }
        return nil
    }

    private func isActiveSession(_ sessionID: UInt64) -> Bool {
        stateQueue.sync {
            currentSessionID == sessionID && isRecording
        }
    }

    /// Must be called on `stateQueue`.
    private func cleanupLocked(cancelPendingContinuation: Bool) -> CheckedContinuation<SpeechRecognitionOutcome, Never>? {
        isRecording = false
        finalTimeoutWorkItem?.cancel()
        finalTimeoutWorkItem = nil
        latchedTerminalOutcome = nil

        let pendingCont: CheckedContinuation<SpeechRecognitionOutcome, Never>?
        if cancelPendingContinuation {
            pendingCont = finalResultContinuation
            finalResultContinuation = nil
        } else {
            pendingCont = nil
        }

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()

        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        speechRecognizer = nil
        latestTranscript = ""

        return pendingCont
    }

    /// Computes a normalized [0.0, 1.0] audio level from real-time PCM RMS amplitude.
    public static func normalizedRMSLevel(from buffer: AVAudioPCMBuffer) -> Double {
        guard let channelData = buffer.floatChannelData?[0] else { return 0.0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0.0 }

        var sumSquares: Float = 0.0
        for i in 0..<frameLength {
            let sample = channelData[i]
            sumSquares += sample * sample
        }

        let rms = sqrt(sumSquares / Float(frameLength))
        return normalizeRMS(Double(rms))
    }

    /// Maps linear RMS amplitude to a perceptually responsive [0.0, 1.0] range.
    public static func normalizeRMS(_ rms: Double) -> Double {
        let clamped = max(rms, 1e-6)
        let db = 20.0 * log10(clamped)
        // -52 dB (quiet room) -> 0.0, -12 dB (clear loud speech) -> 1.0
        let normalized = (db + 52.0) / 40.0
        return max(0.0, min(1.0, normalized))
    }
}
