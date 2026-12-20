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

public final class SpeechRecognizerService {
    public var onPartialResult: ((String) -> Void)?
    public var onAudioLevel: ((Double) -> Void)?
    public var onError: ((Error) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?

    private let stateQueue = DispatchQueue(label: "com.voiceinput.speech.state")
    private var latestTranscript: String = ""
    private var isRecording = false
    private var finalResultContinuation: CheckedContinuation<String, Never>?
    private var finalTimeoutWorkItem: DispatchWorkItem?

    public init() {}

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
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let speech = SFSpeechRecognizer.authorizationStatus() == .authorized
        return (mic, speech)
    }

    public func startRecording(language: RecognitionLanguage) throws {
        cleanupSync()

        let perms = Self.currentPermissions()
        guard perms.microphone else { throw SpeechServiceError.microphoneNotAuthorized }
        guard perms.speech else { throw SpeechServiceError.speechNotAuthorized }

        guard let recognizer = SFSpeechRecognizer(locale: language.locale),
              recognizer.isAvailable else {
            throw SpeechServiceError.recognizerUnavailable(language.locale)
        }

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true

        stateQueue.sync {
            self.latestTranscript = ""
            self.isRecording = true
        }

        self.speechRecognizer = recognizer
        self.audioEngine = engine
        self.recognitionRequest = request

        let inputNode = engine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
            cleanupSync()
            throw SpeechServiceError.audioEngineFailed(
                NSError(domain: "VoiceInput.Audio", code: -1, userInfo: [
                    NSLocalizedDescriptionKey: "Audio input device format is invalid (0 Hz or 0 channels)."
                ])
            )
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            request.append(buffer)
            let level = Self.normalizedRMSLevel(from: buffer)
            DispatchQueue.main.async {
                self?.onAudioLevel?(level)
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            cleanupSync()
            throw SpeechServiceError.audioEngineFailed(error)
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }

            if let result = result {
                let text = result.bestTranscription.formattedString
                var shouldResolveContinuation: CheckedContinuation<String, Never>?

                self.stateQueue.sync {
                    self.latestTranscript = text
                    if result.isFinal, let cont = self.finalResultContinuation {
                        self.finalResultContinuation = nil
                        self.finalTimeoutWorkItem?.cancel()
                        self.finalTimeoutWorkItem = nil
                        shouldResolveContinuation = cont
                    }
                }

                DispatchQueue.main.async {
                    self.onPartialResult?(text)
                }

                if let cont = shouldResolveContinuation {
                    cont.resume(returning: text)
                }
            }

            if let error = error {
                var shouldResolveContinuation: CheckedContinuation<String, Never>?
                var transcript = ""
                var stillRecording = false

                self.stateQueue.sync {
                    transcript = self.latestTranscript
                    stillRecording = self.isRecording
                    if let cont = self.finalResultContinuation {
                        self.finalResultContinuation = nil
                        self.finalTimeoutWorkItem?.cancel()
                        self.finalTimeoutWorkItem = nil
                        shouldResolveContinuation = cont
                    }
                }

                if let cont = shouldResolveContinuation {
                    cont.resume(returning: transcript)
                } else if stillRecording {
                    DispatchQueue.main.async {
                        self.onError?(error)
                    }
                }
            }
        }
    }

    public func stopRecording() async -> String {
        let wasRecording: Bool = stateQueue.sync {
            let current = isRecording
            isRecording = false
            return current
        }

        guard wasRecording else {
            return stateQueue.sync { latestTranscript }
        }

        // Stop capturing audio and signal end of stream
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        recognitionRequest?.endAudio()

        // Wait briefly for the final transcription result before finalizing
        let finalTranscript: String = await withCheckedContinuation { continuation in
            var alreadyDone = false
            stateQueue.sync {
                if recognitionTask == nil {
                    alreadyDone = true
                } else {
                    self.finalResultContinuation = continuation
                    let timeoutItem = DispatchWorkItem { [weak self] in
                        guard let self = self else { return }
                        var contToResume: CheckedContinuation<String, Never>?
                        var fallbackText = ""
                        self.stateQueue.sync {
                            fallbackText = self.latestTranscript
                            contToResume = self.finalResultContinuation
                            self.finalResultContinuation = nil
                            self.finalTimeoutWorkItem = nil
                        }
                        contToResume?.resume(returning: fallbackText)
                    }
                    self.finalTimeoutWorkItem = timeoutItem
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.65, execute: timeoutItem)
                }
            }
            if alreadyDone {
                continuation.resume(returning: stateQueue.sync { latestTranscript })
            }
        }

        cleanupSync()
        return finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func cancelRecording() {
        var contToResume: CheckedContinuation<String, Never>?
        stateQueue.sync {
            isRecording = false
            finalTimeoutWorkItem?.cancel()
            finalTimeoutWorkItem = nil
            contToResume = finalResultContinuation
            finalResultContinuation = nil
        }
        contToResume?.resume(returning: "")
        cleanupSync()
    }

    private func cleanupSync() {
        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()

        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        speechRecognizer = nil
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
