import AppKit
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings.shared
    private let fnMonitor = FnKeyMonitor()
    private lazy var speechService = CompositeSpeechRecognizer(settings: settings)
    private let textInjector = TextInjector()
    private let llmRefiner = LLMRefiner()
    private let focusTracker = WorkspaceFocusTracker()

    private var hudPanel: FloatingHUDPanel!
    private var draftPanel: FloatingDraftPanel!
    private var menuBar: MenuBarController!
    private var sessionController: DictationSessionController!
    private var settingsWindowController: LLMSettingsWindowController?
    private var accessibilityPollTimer: Timer?
    private var settingsObserver: NSObjectProtocol?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        setupHiddenEditMenu()

        hudPanel = FloatingHUDPanel()
        draftPanel = FloatingDraftPanel()
        menuBar = MenuBarController(settings: settings)
        sessionController = DictationSessionController(
            settings: settings,
            speechService: speechService,
            textInjector: textInjector,
            llmRefiner: llmRefiner,
            focusTracker: focusTracker,
            hud: hudPanel
        )

        bindCallbacks()
        fnMonitor.setHotkey(settings.pushToTalkKey)
        startPermissionsAndMonitor()
        speechService.prewarm(language: settings.language)

        // One-time onboarding reminder so new installs know Auto-Enter is enabled by default
        if !settings.didShowAutoEnterOnboarding && settings.autoPressEnter {
            settings.didShowAutoEnterOnboarding = true
            menuBar.setNotice("已默认开启「松手自动回车」，可在设置 → General 关闭")
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard let self = self, case .idle = self.sessionController.state else { return }
                self.hudPanel.showTemporaryNotice("提示：已开启「松手自动回车」，可在设置 → General 关闭")
            }
        }

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .voiceInputSettingsDidChange,
            object: settings,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.refreshPermissionWarnings()
                self.speechService.prewarm(language: self.settings.language)
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
            settingsObserver = nil
        }
        accessibilityPollTimer?.invalidate()
        fnMonitor.stop()
        sessionController?.handleFnCancel()
        speechService.shutdown()
    }

    /// Provides standard Edit shortcuts (Cmd+A/C/V/X/Z) in LSUIElement windows such as Settings.
    private func setupHiddenEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func bindCallbacks() {
        fnMonitor.onFnDown = { [weak self] in
            self?.handleFnDownWithPermissionCheck(handsFreeLocked: false)
        }

        fnMonitor.onFnToggleLocked = { [weak self] in
            self?.handleFnDownWithPermissionCheck(handsFreeLocked: true)
        }

        fnMonitor.onFnUp = { [weak self] in
            _ = self?.sessionController.handleFnUp()
        }

        fnMonitor.onFnCancel = { [weak self] in
            self?.sessionController.handleFnCancel()
        }

        fnMonitor.onEscapePressed = { [weak self] in
            self?.sessionController.handleUserEscapeCancel()
        }

        fnMonitor.onTabPressed = { [weak self] in
            self?.sessionController.handleTabToggleCommandMode()
        }

        fnMonitor.onTapStatusChanged = { [weak self] active in
            guard let self = self else { return }
            if !active {
                self.startAccessibilityPolling()
            }
            self.refreshPermissionWarnings()
        }

        sessionController.onStatusMessage = { [weak self] message in
            self?.menuBar.setNotice(message)
        }

        sessionController.onStateChanged = { [weak self] state in
            self?.syncMenuBarStatus(for: state)
        }

        sessionController.onDraftFallback = { [weak self] text, notice in
            self?.draftPanel.show(text: text, notice: notice)
        }

        menuBar.onOpenLLMSettings = { [weak self] in
            self?.openSettings(pane: .llm)
        }

        menuBar.onOpenASRSettings = { [weak self] in
            self?.openSettings(pane: .speech)
        }

        menuBar.onOpenInbox = { [weak self] in
            self?.openSettings(pane: .history)
        }

        menuBar.onCheckForUpdates = { [weak self] in
            self?.runUpdateCheck()
        }

        // Engine, language, and LLM toggles broadcast `.voiceInputSettingsDidChange`,
        // so MenuBar, Settings, permissions, and prewarm all stay synchronized via one observer.
        menuBar.onSelectHotkey = { [weak self] key in
            self?.fnMonitor.setHotkey(key)
        }

        menuBar.onOpenAccessibilitySettings = { [weak self] in
            self?.openPrivacySettings(anchor: "Privacy_Accessibility", promptAccessibility: true)
        }

        menuBar.onOpenMicrophoneSettings = { [weak self] in
            self?.openPrivacySettings(anchor: "Privacy_Microphone", promptAccessibility: false)
        }

        menuBar.onOpenSpeechSettings = { [weak self] in
            self?.openPrivacySettings(anchor: "Privacy_SpeechRecognition", promptAccessibility: false)
        }

        menuBar.onMenuWillOpen = { [weak self] in
            guard let self = self else { return }
            if !self.fnMonitor.isTapActive && FnKeyMonitor.isAccessibilityGranted(prompt: false) {
                _ = self.fnMonitor.start()
            }
            self.refreshPermissionWarnings()
        }

        menuBar.onOpenAbout = { [weak self] in
            self?.showAboutPanel()
        }

        menuBar.onQuit = {
            NSApp.terminate(nil)
        }
    }

    private func startPermissionsAndMonitor() {
        // Start global hotkey event tap immediately; never block it behind async Mic/Speech dialogs.
        tryStartFnMonitor(promptIfNeeded: true)
        refreshPermissionWarnings()

        let states = SpeechRecognizerService.currentPermissionStates()
        if states.microphone == .notDetermined || states.speech == .notDetermined {
            Task { @MainActor [weak self] in
                _ = await SpeechRecognizerService.requestPermissions()
                self?.refreshPermissionWarnings()
            }
        }
    }

    private func refreshPermissionWarnings() {
        let usingNonApple = settings.isUsingNonAppleASR
        let states = SpeechRecognizerService.currentPermissionStates()
        let axMissing = !FnKeyMonitor.isAccessibilityGranted(prompt: false)
        let tapInactive = !fnMonitor.isTapActive
        let micMissing = states.microphone != .authorized
        let speechMissing = !usingNonApple && states.speech != .authorized

        menuBar.setPermissionWarnings(
            accessibility: axMissing || tapInactive,
            microphone: micMissing,
            speech: speechMissing
        )

        if case .idle = sessionController.state {
            if axMissing {
                menuBar.setStatus(.missingPermission("Accessibility Permission Needed"))
            } else if tapInactive {
                menuBar.setStatus(.missingPermission("Fn Monitor Inactive — Check Accessibility"))
            } else if micMissing {
                menuBar.setStatus(.missingPermission("Microphone Permission Needed"))
            } else if speechMissing {
                menuBar.setStatus(.missingPermission("Speech Recognition Permission Needed"))
            } else {
                menuBar.setStatus(.idle)
            }
        }
    }

    private func tryStartFnMonitor(promptIfNeeded: Bool) {
        let trusted = FnKeyMonitor.isAccessibilityGranted(prompt: promptIfNeeded)
        if trusted && fnMonitor.start() {
            accessibilityPollTimer?.invalidate()
            accessibilityPollTimer = nil
            refreshPermissionWarnings()
        } else {
            refreshPermissionWarnings()
            startAccessibilityPolling()
        }
    }

    private func startAccessibilityPolling() {
        guard accessibilityPollTimer == nil else { return }
        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if FnKeyMonitor.isAccessibilityGranted(prompt: false), self.fnMonitor.start() {
                    self.accessibilityPollTimer?.invalidate()
                    self.accessibilityPollTimer = nil
                    self.refreshPermissionWarnings()
                }
            }
        }
    }

    private func openPrivacySettings(anchor: String, promptAccessibility: Bool) {
        if promptAccessibility {
            _ = FnKeyMonitor.isAccessibilityGranted(prompt: true)
            startAccessibilityPolling()
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func openSettings(pane: LLMSettingsWindowController.Pane) {
        if settingsWindowController == nil {
            let controller = LLMSettingsWindowController(settings: settings, refiner: llmRefiner)
            controller.onSelectHotkey = { [weak self] key in
                self?.fnMonitor.setHotkey(key)
            }
            controller.onOpenPrivacy = { [weak self] anchor, promptAX in
                self?.openPrivacySettings(anchor: anchor, promptAccessibility: promptAX)
            }
            settingsWindowController = controller
        }
        settingsWindowController?.showWindowAndFocus(pane: pane)
    }

    private func runUpdateCheck() {
        hudPanel.showTemporaryNotice(L10n.t("checking_updates"))
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let status = await UpdateChecker.shared.checkForUpdates()
            switch status {
            case .upToDate(let current):
                self.hudPanel.showTemporarySuccess("\(L10n.t("up_to_date")) (v\(current))")
            case .updateAvailable(let latest, let url, _):
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "VoiceInput v\(latest) Available"
                alert.informativeText = "Current version: v\(UpdateChecker.currentVersion). Open GitHub Releases to download?"
                alert.addButton(withTitle: L10n.t("open_release"))
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(url)
                }
            case .failed(let msg):
                self.hudPanel.showTemporaryNotice("Update check failed: \(msg)")
            default:
                break
            }
        }
    }

    private func showAboutPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(
            string: "Hold Fn to dictate anywhere on macOS.\nStreaming Apple Speech Recognition + Optional LLM Refinement.\n\nhttps://github.com/acshameless/voice-input",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits
        ])
    }

    private func handleFnDownWithPermissionCheck(handsFreeLocked: Bool = false) {
        let usingNonApple = settings.isUsingNonAppleASR
        let states = SpeechRecognizerService.currentPermissionStates()

        if states.microphone == .notDetermined || (!usingNonApple && states.speech == .notDetermined) {
            NSApp.activate(ignoringOtherApps: true)
            Task { @MainActor [weak self] in
                _ = await SpeechRecognizerService.requestPermissions()
                self?.refreshPermissionWarnings()
            }
            return
        }

        if states.microphone == .denied {
            refreshPermissionWarnings()
            menuBar.setNotice("Microphone permission denied")
            hudPanel.showTemporaryNotice("Microphone permission denied")
            return
        }

        if !usingNonApple && states.speech == .denied {
            refreshPermissionWarnings()
            menuBar.setNotice("Speech Recognition permission denied")
            hudPanel.showTemporaryNotice("Speech permission denied")
            return
        }

        if handsFreeLocked {
            sessionController.handleFnToggleLocked()
        } else {
            sessionController.handleFnDown()
        }
    }

    private func syncMenuBarStatus(for state: DictationSessionController.SessionState) {
        switch state {
        case .idle:
            refreshPermissionWarnings()
        case .recording(_, let language):
            menuBar.setStatus(.recording(language: language))
        case .stopping:
            menuBar.setStatus(.stopping)
        case .refining:
            menuBar.setStatus(.refining)
        }
    }
}
