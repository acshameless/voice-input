import AppKit
import ApplicationServices
import Foundation

@MainActor
public protocol HUDPresenting: AnyObject {
    func showRecording(placeholder: String)
    func updateAudioLevel(_ normalizedRMS: Double)
    func updateTranscript(_ text: String)
    func showCommandMode(selectedCharCount: Int)
    func showRefining()
    func showTemporarySuccess(_ message: String)
    func showTemporaryNotice(_ message: String)
    func hide(completion: (() -> Void)?)
}

public extension HUDPresenting {
    func showCommandMode(selectedCharCount: Int) {}
}

@MainActor
public protocol FocusTracking: AnyObject {
    var onFrontmostAppChanged: ((pid_t?) -> Void)? { get set }
    func currentFrontmostAppPID() -> pid_t?
    func hasEditableTextInputFocus() -> Bool
    func readSelectedText() -> String?
}

public extension FocusTracking {
    func hasEditableTextInputFocus() -> Bool { true }
    func readSelectedText() -> String? { nil }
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

    /// Reads the currently highlighted text in the focused application via Accessibility API
    /// (zero clipboard side effects) to power Feature #5 Voice Command Mode.
    public func readSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef = focusedRef else {
            return nil
        }
        let element = focusedRef as! AXUIElement
        var selectedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedRef) == .success,
              let text = selectedRef as? String else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 2 ? trimmed : nil
    }
}

/// Coordinates concurrent dictation sessions with strict per-session focus binding (including A->B->A),
/// idempotent stopping, serialized text injection, and non-blocking multi-app recording.
@MainActor
public final class DictationSessionController {
    public enum SessionState: Equatable {
        case idle
        case recording(sessionID: UInt64, language: RecognitionLanguage)
        case stopping(sessionID: UInt64)
        case refining(sessionID: UInt64)
    }

    private enum SessionStage {
        case recording
        case stopping
        case refining
    }

    private struct TrackedSession {
        let sessionID: UInt64
        let targetAppPID: pid_t
        let language: RecognitionLanguage
        var selectedText: String? = nil
        var isCommandMode: Bool = false
        var focusChanged: Bool = false
        var peakRMS: Double = 0.0
        var stage: SessionStage = .recording
        var task: Task<Void, Never>?
    }

    public var onStatusMessage: ((String?) -> Void)?
    public var onStateChanged: ((SessionState) -> Void)?
    public var onDraftFallback: ((String, String) -> Void)?

    public private(set) var state: SessionState = .idle {
        didSet {
            if oldValue != state {
                onStateChanged?(state)
            }
        }
    }

    /// Number of currently active or in-flight background dictation sessions.
    public var activeSessionCount: Int { inFlightSessions.count }

    private let settings: AppSettings
    private let speechService: SpeechRecognizing
    private let textInjector: TextInjecting
    private let llmRefiner: LLMRefining
    private let focusTracker: FocusTracking
    private let hud: HUDPresenting

    private var activeRecordingID: UInt64?
    private var inFlightSessions: [UInt64: TrackedSession] = [:]
    private var isInjecting = false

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
            guard let self = self, !self.inFlightSessions.isEmpty else { return }
            // Latch focus loss independently for every in-flight session whose bound app changed
            for (id, session) in self.inFlightSessions {
                if newPID != session.targetAppPID {
                    self.inFlightSessions[id]?.focusChanged = true
                }
            }
        }

        speechService.onPartialResult = { [weak self] sessionID, text in
            Task { @MainActor [weak self] in
                guard let self = self, self.activeRecordingID == sessionID else { return }
                self.hud.updateTranscript(text)
            }
        }

        speechService.onAudioLevel = { [weak self] sessionID, level in
            Task { @MainActor [weak self] in
                guard let self = self, self.activeRecordingID == sessionID else { return }
                if let currentPeak = self.inFlightSessions[sessionID]?.peakRMS, level > currentPeak {
                    self.inFlightSessions[sessionID]?.peakRMS = level
                }
                self.hud.updateAudioLevel(level)
            }
        }

        speechService.onError = { [weak self] sessionID, error in
            Task { @MainActor [weak self] in
                guard let self = self, let session = self.inFlightSessions[sessionID] else { return }
                guard session.stage == .recording || session.stage == .stopping else { return }
                NSLog("VoiceInput speech error (session \(sessionID)): \(error.localizedDescription)")
                self.speechService.cancelRecording(sessionID: sessionID)
                self.onStatusMessage?("Speech error: \(error.localizedDescription)")
                if self.activeRecordingID == nil || self.activeRecordingID == sessionID {
                    self.hud.showTemporaryNotice("Speech error")
                }
                self.removeSession(sessionID)
            }
        }
    }

    public func handleFnDown() {
        startNewSession(handsFreeLocked: false)
    }

    public func handleFnToggleLocked() {
        startNewSession(handsFreeLocked: true)
    }

    /// Feature #5 (Option C): Press Tab during recording to toggle Voice Command Mode on selected text.
    public func handleTabToggleCommandMode() {
        guard let sessionID = activeRecordingID,
              var session = inFlightSessions[sessionID] else { return }

        if session.selectedText == nil {
            session.selectedText = focusTracker.readSelectedText()
        }
        guard let selected = session.selectedText, !selected.isEmpty else {
            hud.updateTranscript("未检测到选中文本 · 继续普通听写")
            return
        }

        session.isCommandMode.toggle()
        inFlightSessions[sessionID] = session

        if session.isCommandMode {
            hud.showCommandMode(selectedCharCount: selected.count)
        } else {
            hud.updateTranscript("已切回普通听写模式…")
        }
    }

    private func startNewSession(handsFreeLocked: Bool) {
        // Allow starting a brand-new recording even while prior session(s) are still transcribing or refining!
        guard activeRecordingID == nil else { return }

        // Fail-closed: require a known frontmost application PID to bind focus
        guard let frontmostPID = focusTracker.currentFrontmostAppPID() else {
            onStatusMessage?("No focused target app detected")
            hud.showTemporaryNotice("No target app")
            return
        }

        let language = settings.language
        let selectedText = focusTracker.readSelectedText()

        do {
            let sessionID = try speechService.startRecording(language: language)
            inFlightSessions[sessionID] = TrackedSession(
                sessionID: sessionID,
                targetAppPID: frontmostPID,
                language: language,
                selectedText: selectedText,
                stage: .recording
            )
            activeRecordingID = sessionID
            onStatusMessage?(nil)
            refreshDerivedState()
            let placeholder: String
            if handsFreeLocked {
                placeholder = selectedText != nil
                    ? "🔒 连续口述 · 按 Tab 切指令改写"
                    : "🔒 连续口述中 · 再按一次结束"
            } else if selectedText != nil {
                placeholder = "Listening… · 按 Tab 切为指令改写"
            } else if inFlightSessions.count > 1 {
                placeholder = "Listening… (并行 \(inFlightSessions.count - 1))"
            } else {
                placeholder = "Listening…"
            }
            if settings.soundFeedbackEnabled, let sound = NSSound(named: NSSound.Name("Pop")) {
                sound.volume = 0.12
                sound.play()
            }
            hud.showRecording(placeholder: placeholder)
        } catch {
            NSLog("VoiceInput failed to start recording: \(error.localizedDescription)")
            onStatusMessage?(error.localizedDescription)
            hud.showTemporaryNotice(error.localizedDescription)
            refreshDerivedState()
        }
    }

    @discardableResult
    public func handleFnUp() -> Task<Void, Never>? {
        guard let sessionID = activeRecordingID,
              var session = inFlightSessions[sessionID] else { return nil }

        // Synchronously release the mic recording slot so the user can immediately start
        // a concurrent dictation in this app or another app while this one transcribes/refines.
        let stopStartTime = CFAbsoluteTimeGetCurrent()
        activeRecordingID = nil
        session.stage = .stopping
        inFlightSessions[sessionID] = session
        refreshDerivedState()

        if settings.isUsingNonAppleASR {
            hud.updateTranscript("Transcribing…")
        }

        let task = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let outcome = await self.speechService.stopRecording(sessionID: sessionID)

            // Verify session was not cancelled while awaiting
            guard !Task.isCancelled, self.inFlightSessions[sessionID] != nil else {
                return
            }

            let rawText = outcome.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawText.isEmpty else {
                if self.activeRecordingID == nil && self.inFlightSessions.count <= 1 {
                    self.hud.hide(completion: nil)
                }
                self.removeSession(sessionID)
                return
            }

            if outcome.timedOut {
                NSLog("VoiceInput: Final speech result timed out; using latest partial transcript.")
            }

            var finalText = rawText
            let isCommandMode = self.inFlightSessions[sessionID]?.isCommandMode ?? false
            let selectedForCommand = self.inFlightSessions[sessionID]?.selectedText

            if isCommandMode, let selected = selectedForCommand, !selected.isEmpty {
                guard self.settings.isLLMConfigured else {
                    self.onStatusMessage?("指令模式需先配置 AI 大模型 API")
                    if self.activeRecordingID == nil {
                        self.hud.showTemporaryNotice("请先在设置 → AI 精修配置大模型 API")
                    }
                    self.removeSession(sessionID)
                    return
                }
                self.inFlightSessions[sessionID]?.stage = .refining
                self.refreshDerivedState()
                if self.activeRecordingID == nil {
                    self.hud.showRefining()
                }
                let config = self.settings.llmConfiguration
                do {
                    finalText = try await self.llmRefiner.executeVoiceCommand(
                        instruction: rawText,
                        selectedText: selected,
                        configuration: config
                    )
                } catch {
                    guard !Task.isCancelled, self.inFlightSessions[sessionID] != nil else { return }
                    NSLog("VoiceInput Voice Command failed: \(error.localizedDescription)")
                    self.onStatusMessage?("指令执行失败：\(error.localizedDescription)")
                    if self.activeRecordingID == nil {
                        self.hud.showTemporaryNotice("指令执行失败")
                    }
                    self.removeSession(sessionID)
                    return
                }
                guard !Task.isCancelled, self.inFlightSessions[sessionID] != nil else { return }
            } else if self.settings.shouldUseLLM {
                self.inFlightSessions[sessionID]?.stage = .refining
                self.refreshDerivedState()
                if self.activeRecordingID == nil {
                    self.hud.showRefining()
                }

                let config = self.settings.llmConfiguration
                do {
                    finalText = try await self.llmRefiner.refine(text: rawText, configuration: config)
                } catch {
                    // Check cancellation & session identity FIRST so stale cancelled LLM errors
                    // never pollute a newer session's menu notice
                    guard !Task.isCancelled, self.inFlightSessions[sessionID] != nil else {
                        return
                    }
                    NSLog("VoiceInput LLM refinement failed (falling back to raw text): \(error.localizedDescription)")
                    self.onStatusMessage?("LLM failed; injected raw text")
                    finalText = rawText
                }

                // Re-verify session identity after LLM await
                guard !Task.isCancelled, self.inFlightSessions[sessionID] != nil else {
                    return
                }
            }

            // Apply zero-latency local phonetic term fixer + smart punctuation for normal dictation
            if !isCommandMode {
                finalText = LLMRefiner.applyInstantTermCorrections(finalText)
                finalText = SmartPunctuator.punctuate(finalText)
            }
            let peakRMS = self.inFlightSessions[sessionID]?.peakRMS ?? 0.0
            let sessionLang = self.inFlightSessions[sessionID]?.language ?? self.settings.language
            let tone = DetectedTone.infer(text: finalText, peakRMS: peakRMS)
            PersonalVoiceProfileStore.shared.learn(from: finalText)

            let latencyMs = Int((CFAbsoluteTimeGetCurrent() - stopStartTime) * 1000)
            let langWithTone = "\(sessionLang.shortLabel) · \(tone.rawValue)"
            let capturedTargetPID = self.inFlightSessions[sessionID]?.targetAppPID
            let targetAppInfo = AppProfileRuleEngine.appInfo(forPID: capturedTargetPID)

            // Focus validator (fail-closed, includes per-session A->B->A latch, re-checked right before Cmd+V)
            let validateFocus: @MainActor () -> Bool = { [weak self] in
                guard let self = self,
                      let current = self.inFlightSessions[sessionID],
                      !current.focusChanged,
                      let activePID = self.focusTracker.currentFrontmostAppPID() else {
                    return false
                }
                return activePID == current.targetAppPID
            }

            guard validateFocus() else {
                NSLog("VoiceInput: Focus changed during dictation \(sessionID); saving to Draft Pad & clipboard.")
                DictationHistoryStore.shared.append(
                    text: finalText,
                    rawText: rawText,
                    sourceAppName: targetAppInfo.name,
                    engineLabel: self.settings.asrEngine.shortLabel,
                    languageLabel: langWithTone,
                    latencyMs: latencyMs
                )
                ClipboardHistoryStore.shared.captureCurrentSystemClipboard(sourceLabel: "Previous Clipboard")
                ClipboardHistoryStore.shared.append(text: finalText, sourceLabel: targetAppInfo.name ?? "VoiceInput")
                if !self.isInjecting {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(finalText, forType: .string)
                }
                self.onStatusMessage?("Focus changed — saved to 青竹传音箱")
                if self.activeRecordingID == nil {
                    self.hud.showTemporaryNotice("Focus changed — cancelled")
                }
                self.onDraftFallback?(finalText, "窗口已切换，已存传音箱并复制")
                self.removeSession(sessionID)
                return
            }

            let isOwnApp = (capturedTargetPID == ProcessInfo.processInfo.processIdentifier)
            guard !isOwnApp && self.focusTracker.hasEditableTextInputFocus() else {
                NSLog("VoiceInput: Own app or non-text focus; copied transcript to clipboard only.")
                DictationHistoryStore.shared.append(
                    text: finalText,
                    rawText: rawText,
                    sourceAppName: targetAppInfo.name,
                    engineLabel: self.settings.asrEngine.shortLabel,
                    languageLabel: langWithTone,
                    latencyMs: latencyMs
                )
                ClipboardHistoryStore.shared.captureCurrentSystemClipboard(sourceLabel: "Previous Clipboard")
                ClipboardHistoryStore.shared.append(text: finalText, sourceLabel: targetAppInfo.name ?? "VoiceInput")
                if !self.isInjecting {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(finalText, forType: .string)
                }
                if self.settings.soundFeedbackEnabled, let sound = NSSound(named: NSSound.Name("Tink")) {
                    sound.volume = 0.22
                    sound.play()
                }
                self.onStatusMessage?("已复制到剪贴板 (⌘V 粘贴)")
                if self.activeRecordingID == nil {
                    self.hud.showTemporarySuccess("✓ 已复制到剪贴板 (⌘V)")
                }
                self.onDraftFallback?(finalText, "已复制到剪贴板，未自动回车")
                self.removeSession(sessionID)
                return
            }

            // Serialize clipboard + Cmd+V injection so two concurrent sessions never collide
            while self.isInjecting {
                try? await Task.sleep(nanoseconds: 25_000_000)
                guard !Task.isCancelled, self.inFlightSessions[sessionID] != nil else { return }
            }
            self.isInjecting = true
            defer { self.isInjecting = false }

            // Preserve prior clipboard into Clipboard History before paste, then let TextInjector restore it cleanly!
            ClipboardHistoryStore.shared.captureCurrentSystemClipboard(sourceLabel: "Previous Clipboard")
            ClipboardHistoryStore.shared.append(text: finalText, sourceLabel: targetAppInfo.name ?? "VoiceInput")

            if self.activeRecordingID == nil {
                self.hud.hide(completion: nil)
            }
            let shouldAutoEnter = !isCommandMode && AppProfileRuleEngine.shouldAutoPressEnter(
                globalAutoEnter: self.settings.autoPressEnter,
                smartProfilesEnabled: self.settings.smartAppProfilesEnabled,
                category: targetAppInfo.category
            )
            let injectionResult = await self.textInjector.inject(
                finalText,
                pressEnterAfterPaste: shouldAutoEnter,
                validateFocus: validateFocus
            )

            guard self.inFlightSessions[sessionID] != nil else { return }

            switch injectionResult {
            case .injected:
                DictationHistoryStore.shared.append(
                    text: finalText,
                    rawText: rawText,
                    sourceAppName: targetAppInfo.name,
                    engineLabel: self.settings.asrEngine.shortLabel,
                    languageLabel: langWithTone,
                    latencyMs: latencyMs
                )
                if self.settings.soundFeedbackEnabled, let sound = NSSound(named: NSSound.Name("Tink")) {
                    sound.volume = 0.22
                    sound.play()
                }
                if self.activeRecordingID == nil {
                    let toast = shouldAutoEnter
                        ? "✓ 已插入并回车 (\(latencyMs)ms) · 原剪贴板已保留"
                        : "✓ 已插入 (\(latencyMs)ms) · 原剪贴板已保留"
                    self.hud.showTemporarySuccess(toast)
                }
                let hint = shouldAutoEnter
                    ? "已自动回车 · 原剪贴板已保留"
                    : (self.settings.autoPressEnter ? "终端/文档防误发回车 · 已插入" : "已插入 · 原剪贴板已保留")
                self.onDraftFallback?(finalText, hint)
            case .skippedEmpty, .cancelled:
                break
            case .failedFocusMismatch:
                DictationHistoryStore.shared.append(
                    text: finalText,
                    rawText: rawText,
                    sourceAppName: targetAppInfo.name,
                    engineLabel: self.settings.asrEngine.shortLabel,
                    languageLabel: langWithTone,
                    latencyMs: latencyMs
                )
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(finalText, forType: .string)
                self.onStatusMessage?("Focus changed — saved to 青竹传音箱")
                if self.activeRecordingID == nil {
                    self.hud.showTemporaryNotice("Focus changed — cancelled")
                }
                self.onDraftFallback?(finalText, "窗口已切换，已存传音箱并复制")
            case .failedCJKSwitch:
                self.onStatusMessage?("Failed to switch CJK input source; paste cancelled")
                if self.activeRecordingID == nil {
                    self.hud.showTemporaryNotice("Input source switch failed")
                }
            case .failedClipboardWrite:
                self.onStatusMessage?("Failed to write clipboard; paste cancelled")
                if self.activeRecordingID == nil {
                    self.hud.showTemporaryNotice("Clipboard write failed")
                }
            case .failedEventCreation:
                self.onStatusMessage?("Failed to simulate Cmd+V")
                if self.activeRecordingID == nil {
                    self.hud.showTemporaryNotice("Paste failed")
                }
            }

            self.removeSession(sessionID)
        }

        inFlightSessions[sessionID]?.task = task
        return task
    }

    public func handleUserEscapeCancel() {
        guard !inFlightSessions.isEmpty else { return }
        handleFnCancel()
        onStatusMessage?("已取消转录")
        hud.showTemporaryNotice("已取消转录")
    }

    public func handleFnCancel() {
        if let recID = activeRecordingID {
            activeRecordingID = nil
            inFlightSessions[recID]?.task?.cancel()
            inFlightSessions.removeValue(forKey: recID)
            speechService.cancelRecording(sessionID: recID)
            if inFlightSessions.isEmpty {
                hud.hide(completion: nil)
            }
            refreshDerivedState()
            return
        }

        guard !inFlightSessions.isEmpty else { return }
        for (id, session) in inFlightSessions {
            session.task?.cancel()
            speechService.cancelRecording(sessionID: id)
        }
        inFlightSessions.removeAll()
        hud.hide(completion: nil)
        refreshDerivedState()
    }

    private func removeSession(_ sessionID: UInt64) {
        if activeRecordingID == sessionID {
            activeRecordingID = nil
        }
        inFlightSessions.removeValue(forKey: sessionID)
        refreshDerivedState()
    }

    private func refreshDerivedState() {
        if let recID = activeRecordingID, let rec = inFlightSessions[recID] {
            state = .recording(sessionID: recID, language: rec.language)
            return
        }
        if let newest = inFlightSessions.values.max(by: { $0.sessionID < $1.sessionID }) {
            switch newest.stage {
            case .recording:
                state = .recording(sessionID: newest.sessionID, language: newest.language)
            case .stopping:
                state = .stopping(sessionID: newest.sessionID)
            case .refining:
                state = .refining(sessionID: newest.sessionID)
            }
            return
        }
        state = .idle
    }
}
