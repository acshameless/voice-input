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
    private var nextGlobalSessionID: UInt64 = 0
    private var activeSessions: [UInt64: (engine: ASREngine, nativeID: UInt64)] = [:]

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

    private func globalSessionID(for engine: ASREngine, nativeID: UInt64) -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        return activeSessions.first(where: { $0.value.engine == engine && $0.value.nativeID == nativeID })?.key
    }

    private func bindInnerCallbacks() {
        func bind(_ service: SpeechRecognizing, engine: ASREngine) {
            service.onPartialResult = { [weak self] nativeID, text in
                guard let self = self, let gid = self.globalSessionID(for: engine, nativeID: nativeID) else { return }
                self.onPartialResult?(gid, text)
            }
            service.onAudioLevel = { [weak self] nativeID, level in
                guard let self = self, let gid = self.globalSessionID(for: engine, nativeID: nativeID) else { return }
                self.onAudioLevel?(gid, level)
            }
            service.onError = { [weak self] nativeID, error in
                guard let self = self, let gid = self.globalSessionID(for: engine, nativeID: nativeID) else { return }
                self.onError?(gid, error)
            }
        }

        bind(appleSpeech, engine: .appleSpeech)
        bind(localWhisper, engine: .localWhisper)
        bind(whisperASR, engine: .whisperAPI)
    }

    public func startRecording(language: RecognitionLanguage) throws -> UInt64 {
        let engine = resolvedEngine()
        let nativeID: UInt64
        switch engine {
        case .appleSpeech:
            nativeID = try appleSpeech.startRecording(language: language)
        case .localWhisper:
            nativeID = try localWhisper.startRecording(language: language)
        case .whisperAPI:
            nativeID = try whisperASR.startRecording(language: language)
        }

        lock.lock()
        nextGlobalSessionID &+= 1
        if nextGlobalSessionID == 0 { nextGlobalSessionID = 1 }
        let globalID = nextGlobalSessionID
        activeSessions[globalID] = (engine, nativeID)
        lock.unlock()
        return globalID
    }

    public func stopRecording(sessionID: UInt64) async -> SpeechRecognitionOutcome {
        let entry: (engine: ASREngine, nativeID: UInt64)? = {
            lock.lock()
            defer { lock.unlock() }
            return activeSessions.removeValue(forKey: sessionID)
        }()
        guard let entry = entry else {
            return SpeechRecognitionOutcome(text: "", isFinal: false, timedOut: false)
        }

        switch entry.engine {
        case .appleSpeech:
            return await appleSpeech.stopRecording(sessionID: entry.nativeID)
        case .localWhisper:
            return await localWhisper.stopRecording(sessionID: entry.nativeID)
        case .whisperAPI:
            return await whisperASR.stopRecording(sessionID: entry.nativeID)
        }
    }

    public func cancelRecording(sessionID: UInt64?) {
        if let sessionID = sessionID {
            let entry: (engine: ASREngine, nativeID: UInt64)? = {
                lock.lock()
                defer { lock.unlock() }
                return activeSessions.removeValue(forKey: sessionID)
            }()
            if let entry = entry {
                switch entry.engine {
                case .appleSpeech:
                    appleSpeech.cancelRecording(sessionID: entry.nativeID)
                case .localWhisper:
                    localWhisper.cancelRecording(sessionID: entry.nativeID)
                case .whisperAPI:
                    whisperASR.cancelRecording(sessionID: entry.nativeID)
                }
            }
        } else {
            lock.lock()
            activeSessions.removeAll()
            lock.unlock()
            appleSpeech.cancelRecording(sessionID: nil)
            localWhisper.cancelRecording(sessionID: nil)
            whisperASR.cancelRecording(sessionID: nil)
        }
    }
}
