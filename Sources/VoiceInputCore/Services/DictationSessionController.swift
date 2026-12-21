import AppKit
import Foundation

@MainActor
public protocol HUDPresenting: AnyObject {
    func showRecording(placeholder: String)
    func updateAudioLevel(_ normalizedRMS: Double)
    func updateTranscript(_ text: String)
    func showRefining()
    func showTemporaryNotice(_ message: String)
    func hide(completion: (() -> Void)?)
}

@MainActor
public protocol FocusTracking: AnyObject {
    func currentFrontmostAppPID() -> pid_t?
}

@MainActor
public final class WorkspaceFocusTracker: FocusTracking {
    public init() {}

    public func currentFrontmostAppPID() -> pid_t? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }
}

/// Coordinates the full dictation session lifecycle with strict session generation isolation,
/// idempotent stopping, focus binding, and error feedback.
@MainActor
public final class DictationSessionController {
    public enum SessionState: Equatable {
        case idle
        case recording(sessionID: UInt64, language: RecognitionLanguage)
        case stopping(sessionID: UInt64)
        case refining(sessionID: UInt64)
    }

    public var onStatusMessage: ((String?) -> Void)?
    public var onStateChanged: ((SessionState) -> Void)?

    public private(set) var state: SessionState = .idle {
        didSet {
            onStateChanged?(state)
        }
    }

    private let settings: AppSettings
    private let speechService: SpeechRecognizing
    private let textInjector: TextInjecting
    private let llmRefiner: LLMRefining
    private let focusTracker: FocusTracking
    private let hud: HUDPresenting

    private var targetAppPID: pid_t?
    private var activeTask: Task<Void, Never>?

    public init(
        settings: AppSettings,
        speechService: SpeechRecognizing,
        textInjector: TextInjecting,
        llmRefiner: LLMRefining,
        focusTracker: FocusTracking,
        hud: HUDPresenting
    ) {
        self.settings = settings
        self.speechService = speechService
        self.textInjector = textInjector
        self.llmRefiner = llmRefiner
        self.focusTracker = focusTracker
        self.hud = hud

        bindSpeechCallbacks()
    }

    private func bindSpeechCallbacks() {
        speechService.onPartialResult = { [weak self] sessionID, text in
            Task { @MainActor [weak self] in
                guard let self = self,
                      case .recording(let activeID, _) = self.state,
                      activeID == sessionID else { return }
                self.hud.updateTranscript(text)
            }
        }

        speechService.onAudioLevel = { [weak self] sessionID, level in
            Task { @MainActor [weak self] in
                guard let self = self,
                      case .recording(let activeID, _) = self.state,
                      activeID == sessionID else { return }
                self.hud.updateAudioLevel(level)
            }
        }

        speechService.onError = { [weak self] sessionID, error in
            Task { @MainActor [weak self] in
                guard let self = self,
                      case .recording(let activeID, _) = self.state,
                      activeID == sessionID else { return }
                NSLog("VoiceInput speech error: \(error.localizedDescription)")
                self.onStatusMessage?("Speech error: \(error.localizedDescription)")
                self.hud.showTemporaryNotice("Speech error")
            }
        }
    }

    public func handleFnDown() {
        guard case .idle = state else { return }

        let language = settings.language
        targetAppPID = focusTracker.currentFrontmostAppPID()

        do {
            let sessionID = try speechService.startRecording(language: language)
            onStatusMessage?(nil)
            state = .recording(sessionID: sessionID, language: language)
            hud.showRecording(placeholder: "Listening...")
        } catch {
            targetAppPID = nil
            NSLog("VoiceInput failed to start recording: \(error.localizedDescription)")
            onStatusMessage?(error.localizedDescription)
            hud.showTemporaryNotice(error.localizedDescription)
            state = .idle
        }
    }

    @discardableResult
    public func handleFnUp() -> Task<Void, Never>? {
        guard case .recording(let sessionID, _) = state else { return nil }

        // Synchronously transition to .stopping so repeated Fn Up cannot re-enter
        state = .stopping(sessionID: sessionID)
        let capturedTargetPID = targetAppPID

        let task = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let outcome = await self.speechService.stopRecording(sessionID: sessionID)

            // Verify session was not cancelled or superseded while awaiting
            guard case .stopping(let currentID) = self.state, currentID == sessionID else {
                return
            }

            let rawText = outcome.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawText.isEmpty else {
                self.hud.hide(completion: nil)
                self.finishSessionIfCurrent(sessionID)
                return
            }

            if outcome.timedOut {
                NSLog("VoiceInput: Final speech result timed out; using latest partial transcript.")
            }

            var finalText = rawText
            if self.settings.shouldUseLLM {
                self.state = .refining(sessionID: sessionID)
                self.hud.showRefining()

                do {
                    finalText = try await self.llmRefiner.refine(
                        text: rawText,
                        baseURL: self.settings.llmBaseURL,
                        apiKey: self.settings.llmAPIKey,
                        model: self.settings.llmModel
                    )
                } catch {
                    NSLog("VoiceInput LLM refinement failed (falling back to raw text): \(error.localizedDescription)")
                    self.onStatusMessage?("LLM failed; injected raw text")
                    finalText = rawText
                }

                // Re-verify session identity after LLM await
                guard case .refining(let currentID) = self.state, currentID == sessionID else {
                    return
                }
            }

            // Focus binding check before injection
            let currentPID = self.focusTracker.currentFrontmostAppPID()
            if let expectedPID = capturedTargetPID, let activePID = currentPID, expectedPID != activePID {
                NSLog("VoiceInput: Focus changed during dictation (PID \(expectedPID) -> \(activePID)); cancelling injection.")
                self.onStatusMessage?("Focus changed — injection cancelled")
                self.hud.showTemporaryNotice("Focus changed — cancelled")
                self.finishSessionIfCurrent(sessionID)
                return
            }

            self.hud.hide(completion: nil)
            let injectionResult = await self.textInjector.inject(finalText)
            if injectionResult == .failedCJKSwitch {
                self.onStatusMessage?("Failed to switch CJK input source; paste cancelled")
            } else if injectionResult == .failedEventCreation {
                self.onStatusMessage?("Failed to simulate Cmd+V")
            }

            self.finishSessionIfCurrent(sessionID)
        }

        activeTask = task
        return task
    }

    public func handleFnCancel() {
        switch state {
        case .idle:
            return
        case .recording(let sessionID, _), .stopping(let sessionID), .refining(let sessionID):
            activeTask?.cancel()
            activeTask = nil
            speechService.cancelRecording(sessionID: sessionID)
            hud.hide(completion: nil)
            targetAppPID = nil
            state = .idle
        }
    }

    private func finishSessionIfCurrent(_ sessionID: UInt64) {
        switch state {
        case .recording(let id, _), .stopping(let id), .refining(let id):
            guard id == sessionID else { return }
            activeTask = nil
            targetAppPID = nil
            state = .idle
        case .idle:
            break
        }
    }
}
