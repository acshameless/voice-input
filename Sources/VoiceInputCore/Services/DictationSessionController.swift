import AppKit
import ApplicationServices
import Foundation

@MainActor
public protocol HUDPresenting: AnyObject {
    func showRecording(placeholder: String)
    func updateAudioLevel(_ normalizedRMS: Double)
    func updateTranscript(_ text: String)
    func showRefining()
    func showTemporarySuccess(_ message: String)
    func showTemporaryNotice(_ message: String)
    func hide(completion: (() -> Void)?)
}

@MainActor
public protocol FocusTracking: AnyObject {
    var onFrontmostAppChanged: ((pid_t?) -> Void)? { get set }
    func currentFrontmostAppPID() -> pid_t?
    func hasEditableTextInputFocus() -> Bool
}

public extension FocusTracking {
    func hasEditableTextInputFocus() -> Bool { true }
}

@MainActor
public final class WorkspaceFocusTracker: FocusTracking {
    public var onFrontmostAppChanged: ((pid_t?) -> Void)?
    private var observer: NSObjectProtocol?

    public init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            Task { @MainActor [weak self] in
                self?.onFrontmostAppChanged?(pid)
            }
        }
    }

    deinit {
        if let observer = observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    public func currentFrontmostAppPID() -> pid_t? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    /// Only returns `false` when macOS Accessibility explicitly reports a focused non-text control
    /// (e.g. a Button, Menu, Outline/Finder list, Image). If an app (such as Electron/Chrome/IDE/Terminal)
    /// does not expose AX focus or returns a generic container, returns `true` so direct paste always works.
    public func hasEditableTextInputFocus() -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef = focusedRef else {
            return true
        }
        let element = focusedRef as! AXUIElement

        var valueSettable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &valueSettable) == .success,
           valueSettable.boolValue {
            return true
        }
        var rangeSettable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &rangeSettable) == .success,
           rangeSettable.boolValue {
            return true
        }

        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String {
            let strictlyNonTextRoles: Set<String> = [
                kAXButtonRole as String,
                kAXImageRole as String,
                kAXToolbarRole as String,
                kAXMenuBarRole as String,
                kAXMenuRole as String,
                kAXOutlineRole as String,
                kAXTableRole as String,
                kAXListRole as String,
                kAXCheckBoxRole as String,
                kAXRadioButtonRole as String,
                kAXPopUpButtonRole as String,
                kAXSliderRole as String,
                kAXTabGroupRole as String
            ]
            if strictlyNonTextRoles.contains(role) {
                return false
            }
        }

        return true
    }
}

/// Coordinates the full dictation session lifecycle with strict session generation isolation,
/// idempotent stopping, fail-closed focus binding (including A->B->A detection), and error feedback.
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
    public var onDraftFallback: ((String, String) -> Void)?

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
    private var focusChangedDuringSession = false
    private var sessionPeakRMS: Double = 0.0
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

        bindCallbacks()
    }

    private func bindCallbacks() {
        focusTracker.onFrontmostAppChanged = { [weak self] newPID in
            guard let self = self else { return }
            guard case .idle = self.state else {
                // Any switch away from the bound target PID (including nil or A->B->A) latches focus loss
                if let expected = self.targetAppPID, newPID != expected {
                    self.focusChangedDuringSession = true
                }
                return
            }
        }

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
                if level > self.sessionPeakRMS { self.sessionPeakRMS = level }
                self.hud.updateAudioLevel(level)
            }
        }

        speechService.onError = { [weak self] sessionID, error in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let matchesActive: Bool
                switch self.state {
                case .recording(let activeID, _), .stopping(let activeID):
                    matchesActive = (activeID == sessionID)
                case .idle, .refining:
                    matchesActive = false
                }
                guard matchesActive else { return }
                NSLog("VoiceInput speech error: \(error.localizedDescription)")
                self.speechService.cancelRecording(sessionID: sessionID)
                self.onStatusMessage?("Speech error: \(error.localizedDescription)")
                self.hud.showTemporaryNotice("Speech error")
                self.finishSessionIfCurrent(sessionID)
            }
        }
    }

    public func handleFnDown() {
        guard case .idle = state else { return }

        // Fail-closed: require a known frontmost application PID to bind focus
        guard let frontmostPID = focusTracker.currentFrontmostAppPID() else {
            onStatusMessage?("No focused target app detected")
            hud.showTemporaryNotice("No target app")
            return
        }

        let language = settings.language
        targetAppPID = frontmostPID
        focusChangedDuringSession = false
        sessionPeakRMS = 0.0

        do {
            let sessionID = try speechService.startRecording(language: language)
            onStatusMessage?(nil)
            state = .recording(sessionID: sessionID, language: language)
            hud.showRecording(placeholder: "Listening...")
        } catch {
            targetAppPID = nil
            focusChangedDuringSession = false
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
        let stopStartTime = CFAbsoluteTimeGetCurrent()
        state = .stopping(sessionID: sessionID)
        let capturedTargetPID = targetAppPID
        if settings.isUsingNonAppleASR {
            hud.updateTranscript("Transcribing…")
        }

        let task = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let outcome = await self.speechService.stopRecording(sessionID: sessionID)

            // Verify session was not cancelled or superseded while awaiting
            guard !Task.isCancelled,
                  case .stopping(let currentID) = self.state,
                  currentID == sessionID else {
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

                let config = self.settings.llmConfiguration
                do {
                    finalText = try await self.llmRefiner.refine(text: rawText, configuration: config)
                } catch {
                    // Check cancellation & session identity FIRST so stale cancelled LLM errors
                    // never pollute a newer session's menu notice
                    guard !Task.isCancelled,
                          case .refining(let currentID) = self.state,
                          currentID == sessionID else {
                        return
                    }
                    NSLog("VoiceInput LLM refinement failed (falling back to raw text): \(error.localizedDescription)")
                    self.onStatusMessage?("LLM failed; injected raw text")
                    finalText = rawText
                }

                // Re-verify session identity after LLM await
                guard !Task.isCancelled,
                      case .refining(let currentID) = self.state,
                      currentID == sessionID else {
                    return
                }
            }

            // Apply zero-latency smart punctuation (tone/pause/rhythm) when text lacks natural punctuation
            finalText = SmartPunctuator.punctuate(finalText)
            let tone = DetectedTone.infer(text: finalText, peakRMS: self.sessionPeakRMS)
            PersonalVoiceProfileStore.shared.learn(from: finalText)

            let latencyMs = Int((CFAbsoluteTimeGetCurrent() - stopStartTime) * 1000)
            let langWithTone = "\(self.settings.language.shortLabel) · \(tone.rawValue)"

            // Focus validator (fail-closed, includes A->B->A latch, re-checked synchronously right before Cmd+V)
            let validateFocus: @MainActor () -> Bool = { [weak self] in
                guard let self = self,
                      let expectedPID = capturedTargetPID,
                      !self.focusChangedDuringSession,
                      let activePID = self.focusTracker.currentFrontmostAppPID() else {
                    return false
                }
                return activePID == expectedPID
            }

            guard validateFocus() else {
                NSLog("VoiceInput: Focus changed during dictation; saving to Draft Pad & clipboard.")
                DictationHistoryStore.shared.append(
                    text: finalText,
                    engineLabel: self.settings.asrEngine.shortLabel,
                    languageLabel: langWithTone,
                    latencyMs: latencyMs
                )
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(finalText, forType: .string)
                self.onStatusMessage?("Focus changed — saved to 青竹传音符")
                self.hud.showTemporaryNotice("Focus changed — cancelled")
                self.onDraftFallback?(finalText, "窗口已切换，已自动复制")
                self.finishSessionIfCurrent(sessionID)
                return
            }

            // If focused inside our own app OR cursor is NOT inside an editable text field,
            // copy to clipboard ONLY (do not paste or press Enter).
            let isOwnApp = (capturedTargetPID == ProcessInfo.processInfo.processIdentifier)
            guard !isOwnApp && self.focusTracker.hasEditableTextInputFocus() else {
                NSLog("VoiceInput: Own app or non-text focus; copied transcript to clipboard only.")
                DictationHistoryStore.shared.append(
                    text: finalText,
                    engineLabel: self.settings.asrEngine.shortLabel,
                    languageLabel: langWithTone,
                    latencyMs: latencyMs
                )
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(finalText, forType: .string)
                if self.settings.soundFeedbackEnabled, let sound = NSSound(named: NSSound.Name("Tink")) {
                    sound.volume = 0.22
                    sound.play()
                }
                self.onStatusMessage?("已复制到剪贴板 (⌘V 粘贴)")
                self.hud.showTemporarySuccess("✓ 已复制到剪贴板 (⌘V)")
                self.onDraftFallback?(finalText, "已复制到剪贴板，未自动回车")
                self.finishSessionIfCurrent(sessionID)
                return
            }

            self.hud.hide(completion: nil)
            let shouldAutoEnter = self.settings.autoPressEnter
            let injectionResult = await self.textInjector.inject(
                finalText,
                pressEnterAfterPaste: shouldAutoEnter,
                validateFocus: validateFocus
            )

            guard self.isCurrentSession(sessionID) else { return }

            switch injectionResult {
            case .injected:
                DictationHistoryStore.shared.append(
                    text: finalText,
                    engineLabel: self.settings.asrEngine.shortLabel,
                    languageLabel: langWithTone,
                    latencyMs: latencyMs
                )
                // Always keep latest transcript on clipboard so user can also Cmd+V anytime
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(finalText, forType: .string)
                if self.settings.soundFeedbackEnabled, let sound = NSSound(named: NSSound.Name("Tink")) {
                    sound.volume = 0.22
                    sound.play()
                }
                let toast = shouldAutoEnter
                    ? "✓ 已插入并回车 · 已复制到剪贴板 (⌘V)"
                    : "✓ 已插入 · 已复制到剪贴板 (⌘V)"
                self.hud.showTemporarySuccess(toast)
                self.onDraftFallback?(finalText, shouldAutoEnter ? "已自动回车 · 悬停可编辑" : "已插入并复制 · 悬停可编辑")
            case .skippedEmpty, .cancelled:
                break
            case .failedFocusMismatch:
                DictationHistoryStore.shared.append(
                    text: finalText,
                    engineLabel: self.settings.asrEngine.shortLabel,
                    languageLabel: langWithTone,
                    latencyMs: latencyMs
                )
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(finalText, forType: .string)
                self.onStatusMessage?("Focus changed — saved to 青竹传音符")
                self.hud.showTemporaryNotice("Focus changed — cancelled")
                self.onDraftFallback?(finalText, "窗口已切换，已自动复制")
            case .failedCJKSwitch:
                self.onStatusMessage?("Failed to switch CJK input source; paste cancelled")
                self.hud.showTemporaryNotice("Input source switch failed")
            case .failedClipboardWrite:
                self.onStatusMessage?("Failed to write clipboard; paste cancelled")
                self.hud.showTemporaryNotice("Clipboard write failed")
            case .failedEventCreation:
                self.onStatusMessage?("Failed to simulate Cmd+V")
                self.hud.showTemporaryNotice("Paste failed")
            }

            self.finishSessionIfCurrent(sessionID)
        }

        activeTask = task
        return task
    }

    public func handleUserEscapeCancel() {
        guard case .idle = state else {
            handleFnCancel()
            onStatusMessage?("已取消转录")
            hud.showTemporaryNotice("已取消转录")
            return
        }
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
            focusChangedDuringSession = false
            state = .idle
        }
    }

    private func isCurrentSession(_ sessionID: UInt64) -> Bool {
        switch state {
        case .recording(let id, _), .stopping(let id), .refining(let id):
            return id == sessionID
        case .idle:
            return false
        }
    }

    private func finishSessionIfCurrent(_ sessionID: UInt64) {
        switch state {
        case .recording(let id, _), .stopping(let id), .refining(let id):
            guard id == sessionID else { return }
            activeTask = nil
            targetAppPID = nil
            focusChangedDuringSession = false
            state = .idle
        case .idle:
            break
        }
    }
}
