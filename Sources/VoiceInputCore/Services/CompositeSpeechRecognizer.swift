import Foundation

/// Routes speech recognition dynamically to built-in Apple Speech (streaming),
/// Local Offline Whisper (`whisper.cpp` Metal-accelerated), or Cloud Multilingual ASR
/// based on `AppSettings.asrEngine`.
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
    private let localWhisper: LocalWhisperService
    private let whisperASR: WhisperTranscriptionService

    private let lock = NSLock()
    private var activeEngineBySession: [UInt64: ASREngine] = [:]

    public init(
        settings: AppSettings = .shared,
        appleSpeech: SpeechRecognizerService = SpeechRecognizerService(),
        localWhisper: LocalWhisperService? = nil,
        whisperASR: WhisperTranscriptionService? = nil
    ) {
        self.settings = settings
        self.appleSpeech = appleSpeech
        let sharedRecorder = FastPCMAudioRecorder()
        self.localWhisper = localWhisper ?? LocalWhisperService(settings: settings, recorder: sharedRecorder)
        self.whisperASR = whisperASR ?? WhisperTranscriptionService(settings: settings, recorder: sharedRecorder)
        bindInnerCallbacks()
    }

    public func prewarm(language: RecognitionLanguage) {
        switch resolvedEngine() {
        case .appleSpeech:
            appleSpeech.prewarm(language: language)
            localWhisper.shutdownServer()
        case .localWhisper:
            localWhisper.prewarm()
        case .whisperAPI:
            whisperASR.prewarm()
            localWhisper.shutdownServer()
        }
    }

    public func shutdown() {
        localWhisper.shutdownServer()
    }

    private func resolvedEngine() -> ASREngine {
        switch settings.asrEngine {
        case .localWhisper:
            return settings.isLocalWhisperReady ? .localWhisper : .appleSpeech
        case .whisperAPI:
            return settings.isWhisperASRConfigured ? .whisperAPI : .appleSpeech
        case .appleSpeech:
            return .appleSpeech
        }
    }

    private func bindInnerCallbacks() {
        let forwardPartial: (UInt64, String) -> Void = { [weak self] id, text in
            self?.onPartialResult?(id, text)
        }
        let forwardLevel: (UInt64, Double) -> Void = { [weak self] id, level in
            self?.onAudioLevel?(id, level)
        }
        let forwardError: (UInt64, Error) -> Void = { [weak self] id, error in
            self?.onError?(id, error)
        }

        appleSpeech.onPartialResult = forwardPartial
        appleSpeech.onAudioLevel = forwardLevel
        appleSpeech.onError = forwardError

        localWhisper.onPartialResult = forwardPartial
        localWhisper.onAudioLevel = forwardLevel
        localWhisper.onError = forwardError

        whisperASR.onPartialResult = forwardPartial
        whisperASR.onAudioLevel = forwardLevel
        whisperASR.onError = forwardError
    }

    public func startRecording(language: RecognitionLanguage) throws -> UInt64 {
        let engine = resolvedEngine()
        let sessionID: UInt64
        switch engine {
        case .appleSpeech:
            sessionID = try appleSpeech.startRecording(language: language)
        case .localWhisper:
            sessionID = try localWhisper.startRecording(language: language)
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
        case .localWhisper:
            return await localWhisper.stopRecording(sessionID: sessionID)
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
            case .localWhisper:
                localWhisper.cancelRecording(sessionID: sessionID)
            case .whisperAPI:
                whisperASR.cancelRecording(sessionID: sessionID)
            case nil:
                appleSpeech.cancelRecording(sessionID: sessionID)
                localWhisper.cancelRecording(sessionID: sessionID)
                whisperASR.cancelRecording(sessionID: sessionID)
            }
        } else {
            lock.lock()
            activeEngineBySession.removeAll()
            lock.unlock()
            appleSpeech.cancelRecording(sessionID: nil)
            localWhisper.cancelRecording(sessionID: nil)
            whisperASR.cancelRecording(sessionID: nil)
        }
    }
}
