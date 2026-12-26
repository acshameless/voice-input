import Foundation

/// Routes speech recognition dynamically to either built-in Apple Speech (streaming)
/// or Multilingual Whisper/SenseVoice ASR based on `AppSettings.asrEngine`.
public final class CompositeSpeechRecognizer: SpeechRecognizing {
    public var onPartialResult: ((UInt64, String) -> Void)? {
        didSet { bindInnerCallbacks() }
    }
    public var onAudioLevel: ((UInt64, Double) -> Void)? {
        didSet { bindInnerCallbacks() }
    }
    public var onError: ((UInt64, Error) -> Void)? {
        didSet { bindInnerCallbacks() }
    }

    private let settings: AppSettings
    private let appleSpeech: SpeechRecognizerService
    private let whisperASR: WhisperTranscriptionService

    private let lock = NSLock()
    private var activeEngineBySession: [UInt64: ASREngine] = [:]

    public init(
        settings: AppSettings = .shared,
        appleSpeech: SpeechRecognizerService = SpeechRecognizerService(),
        whisperASR: WhisperTranscriptionService? = nil
    ) {
        self.settings = settings
        self.appleSpeech = appleSpeech
        self.whisperASR = whisperASR ?? WhisperTranscriptionService(settings: settings)
        bindInnerCallbacks()
    }

    private func bindInnerCallbacks() {
        appleSpeech.onPartialResult = { [weak self] id, text in
            self?.onPartialResult?(id, text)
        }
        appleSpeech.onAudioLevel = { [weak self] id, level in
            self?.onAudioLevel?(id, level)
        }
        appleSpeech.onError = { [weak self] id, error in
            self?.onError?(id, error)
        }

        whisperASR.onPartialResult = { [weak self] id, text in
            self?.onPartialResult?(id, text)
        }
        whisperASR.onAudioLevel = { [weak self] id, level in
            self?.onAudioLevel?(id, level)
        }
        whisperASR.onError = { [weak self] id, error in
            self?.onError?(id, error)
        }
    }

    public func startRecording(language: RecognitionLanguage) throws -> UInt64 {
        let engine = (settings.asrEngine == .whisperAPI && settings.isWhisperASRConfigured)
            ? ASREngine.whisperAPI
            : ASREngine.appleSpeech

        let sessionID: UInt64
        switch engine {
        case .appleSpeech:
            sessionID = try appleSpeech.startRecording(language: language)
        case .whisperAPI:
            sessionID = try whisperASR.startRecording(language: language)
        }

        lock.lock()
        activeEngineBySession[sessionID] = engine
        lock.unlock()
        return sessionID
    }

    public func stopRecording(sessionID: UInt64) async -> SpeechRecognitionOutcome {
        let engine: ASREngine = {
            lock.lock()
            defer { lock.unlock() }
            return activeEngineBySession.removeValue(forKey: sessionID) ?? .appleSpeech
        }()

        switch engine {
        case .appleSpeech:
            return await appleSpeech.stopRecording(sessionID: sessionID)
        case .whisperAPI:
            return await whisperASR.stopRecording(sessionID: sessionID)
        }
    }

    public func cancelRecording(sessionID: UInt64?) {
        if let sessionID = sessionID {
            let engine: ASREngine? = {
                lock.lock()
                defer { lock.unlock() }
                return activeEngineBySession.removeValue(forKey: sessionID)
            }()
            switch engine {
            case .appleSpeech:
                appleSpeech.cancelRecording(sessionID: sessionID)
            case .whisperAPI:
                whisperASR.cancelRecording(sessionID: sessionID)
            case nil:
                appleSpeech.cancelRecording(sessionID: sessionID)
                whisperASR.cancelRecording(sessionID: sessionID)
            }
        } else {
            lock.lock()
            activeEngineBySession.removeAll()
            lock.unlock()
            appleSpeech.cancelRecording(sessionID: nil)
            whisperASR.cancelRecording(sessionID: nil)
        }
    }
}
