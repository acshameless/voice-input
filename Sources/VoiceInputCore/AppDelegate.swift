import AppKit
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum SessionState {
        case idle
        case recording
        case refining
    }

    private let settings = AppSettings.shared
    private let fnMonitor = FnKeyMonitor()
    private let speechService = SpeechRecognizerService()
    private let textInjector = TextInjector()
    private let llmRefiner = LLMRefiner()

    private var hudPanel: FloatingHUDPanel!
    private var menuBar: MenuBarController!
    private var settingsWindowController: LLMSettingsWindowController?
    private var accessibilityPollTimer: Timer?

    private var state: SessionState = .idle

    public func applicationDidFinishLaunching(_ notification: Notification) {
        setupHiddenEditMenu()

        hudPanel = FloatingHUDPanel()
        menuBar = MenuBarController(settings: settings)

        bindCallbacks()
        startPermissionsAndMonitor()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        accessibilityPollTimer?.invalidate()
        fnMonitor.stop()
        speechService.cancelRecording()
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
            self?.handleFnDown()
        }

        fnMonitor.onFnUp = { [weak self] in
            self?.handleFnUp()
        }

        fnMonitor.onFnCancel = { [weak self] in
            self?.handleFnCancel()
        }

        speechService.onPartialResult = { [weak self] text in
            guard let self = self, self.state == .recording else { return }
            self.hudPanel.updateTranscript(text)
        }

        speechService.onAudioLevel = { [weak self] level in
            guard let self = self, self.state == .recording else { return }
            self.hudPanel.updateAudioLevel(level)
        }

        speechService.onError = { [weak self] error in
            guard let self = self, self.state == .recording else { return }
            NSLog("VoiceInput speech error: \(error.localizedDescription)")
        }

        menuBar.onOpenLLMSettings = { [weak self] in
            self?.openLLMSettings()
        }

        menuBar.onRequestPermissions = { [weak self] in
            self?.promptForPermissions()
        }

        menuBar.onQuit = {
            NSApp.terminate(nil)
        }
    }

    private func startPermissionsAndMonitor() {
        Task { @MainActor [weak self] in
            _ = await SpeechRecognizerService.requestPermissions()
            self?.tryStartFnMonitor(promptIfNeeded: true)
        }
    }

    private func tryStartFnMonitor(promptIfNeeded: Bool) {
        let trusted = FnKeyMonitor.isAccessibilityGranted(prompt: promptIfNeeded)
        if trusted && fnMonitor.start() {
            accessibilityPollTimer?.invalidate()
            accessibilityPollTimer = nil
            menuBar.setStatus(.idle)
        } else {
            menuBar.setStatus(.missingAccessibility)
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
                    self.menuBar.setStatus(.idle)
                }
            }
        }
    }

    private func promptForPermissions() {
        _ = FnKeyMonitor.isAccessibilityGranted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startAccessibilityPolling()
    }

    private func openLLMSettings() {
        if settingsWindowController == nil {
            let controller = LLMSettingsWindowController(settings: settings, refiner: llmRefiner)
            controller.onSettingsSaved = { [weak self] in
                self?.menuBar.refreshMenuState()
            }
            settingsWindowController = controller
        }
        settingsWindowController?.showWindowAndFocus()
    }

    private func handleFnDown() {
        guard state == .idle else { return }

        let perms = SpeechRecognizerService.currentPermissions()
        guard perms.microphone && perms.speech else {
            Task { @MainActor in
                _ = await SpeechRecognizerService.requestPermissions()
            }
            return
        }

        do {
            try speechService.startRecording(language: settings.language)
            state = .recording
            menuBar.setStatus(.recording)
            hudPanel.showRecording(placeholder: "Listening...")
        } catch {
            NSLog("VoiceInput failed to start recording: \(error.localizedDescription)")
            state = .idle
            menuBar.setStatus(.idle)
        }
    }

    private func handleFnUp() {
        guard state == .recording else { return }

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let rawText = await self.speechService.stopRecording()

            guard !rawText.isEmpty else {
                self.hudPanel.hide()
                self.state = .idle
                self.menuBar.setStatus(.idle)
                return
            }

            var finalText = rawText
            if self.settings.shouldUseLLM {
                self.state = .refining
                self.menuBar.setStatus(.refining)
                self.hudPanel.showRefining()

                do {
                    finalText = try await self.llmRefiner.refine(
                        text: rawText,
                        baseURL: self.settings.llmBaseURL,
                        apiKey: self.settings.llmAPIKey,
                        model: self.settings.llmModel
                    )
                } catch {
                    NSLog("VoiceInput LLM refinement failed (falling back to raw text): \(error.localizedDescription)")
                    finalText = rawText
                }
            }

            self.hudPanel.hide()
            await self.textInjector.inject(finalText)

            self.state = .idle
            self.menuBar.setStatus(.idle)
        }
    }

    private func handleFnCancel() {
        guard state == .recording else { return }
        speechService.cancelRecording()
        hudPanel.hide()
        state = .idle
        menuBar.setStatus(.idle)
    }
}
