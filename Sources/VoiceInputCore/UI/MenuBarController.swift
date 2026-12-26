import AppKit
import Foundation

@MainActor
public final class MenuBarController: NSObject, NSMenuDelegate {
    public enum Status: Equatable {
        case idle
        case recording(language: RecognitionLanguage)
        case stopping
        case refining
        case missingPermission(String)
    }

    public var onSelectLanguage: ((RecognitionLanguage) -> Void)?
    public var onSelectASREngine: ((ASREngine) -> Void)?
    public var onSelectHotkey: ((PushToTalkKey) -> Void)?
    public var onToggleLLM: ((Bool) -> Void)?
    public var onOpenLLMSettings: (() -> Void)?
    public var onOpenASRSettings: (() -> Void)?
    public var onOpenInbox: (() -> Void)?
    public var onCheckForUpdates: (() -> Void)?
    public var onOpenAccessibilitySettings: (() -> Void)?
    public var onOpenMicrophoneSettings: (() -> Void)?
    public var onOpenSpeechSettings: (() -> Void)?
    public var onMenuWillOpen: (() -> Void)?
    public var onOpenAbout: (() -> Void)?
    public var onQuit: (() -> Void)?

    private let settings: AppSettings
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private let statusMenuItem = NSMenuItem(title: "Hold Fn to Dictate", action: nil, keyEquivalent: "")
    private let noticeMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let accessibilityItem = NSMenuItem(title: "Grant Accessibility Permission…", action: #selector(handleOpenAccessibility), keyEquivalent: "")
    private let microphoneItem = NSMenuItem(title: "Grant Microphone Permission…", action: #selector(handleOpenMicrophone), keyEquivalent: "")
    private let speechItem = NSMenuItem(title: "Grant Speech Recognition Permission…", action: #selector(handleOpenSpeech), keyEquivalent: "")

    private var languageMenuItems: [RecognitionLanguage: NSMenuItem] = [:]
    private let languageParent = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let llmEnableItem = NSMenuItem(title: "", action: #selector(handleToggleLLM), keyEquivalent: "")
    private let inboxParent = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let recentSubmenu = NSMenu(title: "Inbox")
    private let settingsItem = NSMenuItem(title: "", action: #selector(handleOpenASRSettings), keyEquivalent: ",")
    private let checkUpdatesItem = NSMenuItem(title: "", action: #selector(handleCheckForUpdates), keyEquivalent: "")
    private let aboutItem = NSMenuItem(title: "", action: #selector(handleOpenAbout), keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "", action: #selector(handleQuit), keyEquivalent: "q")
    private var historyObserver: NSObjectProtocol?
    private var clipboardObserver: NSObjectProtocol?

    private var currentStatus: Status = .idle
    private var missingAccessibility = false
    private var missingMicrophone = false
    private var missingSpeech = false
    private var lastNotice: String?
    private var pulseTimer: Timer?
    private var pulsePhase = false
    private var settingsObserver: NSObjectProtocol?

    public init(settings: AppSettings = .shared) {
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusItem()
        buildMenu()
        refreshMenuState()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .voiceInputSettingsDidChange,
            object: settings,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshMenuState()
            }
        }
        historyObserver = NotificationCenter.default.addObserver(
            forName: .voiceInputHistoryDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildRecentMenu()
            }
        }
        clipboardObserver = NotificationCenter.default.addObserver(
            forName: .voiceInputClipboardHistoryDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildRecentMenu()
            }
        }
        rebuildRecentMenu()
    }

    deinit {
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = historyObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = clipboardObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func configureStatusItem() {
        updateIcon(for: .idle)
        menu.delegate = self
        statusItem.menu = menu
    }

    public func menuWillOpen(_ menu: NSMenu) {
        onMenuWillOpen?()
    }

    /// Clean, Apple-HIG menu bar hierarchy:
    /// 1. Live status & active engine summary (plus permission actions only when needed)
    /// 2. Daily quick actions: Language, 1-click AI Refinement toggle, Recent Dictations
    /// 3. Direct top-level navigation: 青竹传音箱 (Inbox & Clipboard) and Settings… (⌘,)
    /// 4. About & Quit
    private func buildMenu() {
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        noticeMenuItem.isEnabled = false
        noticeMenuItem.isHidden = true
        menu.addItem(noticeMenuItem)

        accessibilityItem.target = self
        accessibilityItem.isHidden = true
        menu.addItem(accessibilityItem)

        microphoneItem.target = self
        microphoneItem.isHidden = true
        menu.addItem(microphoneItem)

        speechItem.target = self
        speechItem.isHidden = true
        menu.addItem(speechItem)

        menu.addItem(.separator())

        // 1. Recognition Language switcher
        languageParent.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        let languageSubmenu = NSMenu(title: "Language")
        languageSubmenu.autoenablesItems = false
        for lang in RecognitionLanguage.allCases {
            let item = NSMenuItem(title: lang.displayName, action: #selector(handleSelectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lang.rawValue
            languageSubmenu.addItem(item)
            languageMenuItems[lang] = item
        }
        languageParent.submenu = languageSubmenu
        menu.addItem(languageParent)

        // 2. Direct 1-click AI Refinement toggle
        llmEnableItem.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        llmEnableItem.target = self
        menu.addItem(llmEnableItem)

        // 3. Direct Transcript Inbox & Clipboard submenu (click any item to copy immediately!)
        inboxParent.image = NSImage(systemSymbolName: "tray.full", accessibilityDescription: nil)
        inboxParent.submenu = recentSubmenu
        menu.addItem(inboxParent)

        menu.addItem(.separator())

        // 4. Settings & Update Check
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        settingsItem.target = self
        menu.addItem(settingsItem)

        checkUpdatesItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        checkUpdatesItem.target = self
        menu.addItem(checkUpdatesItem)

        menu.addItem(.separator())

        aboutItem.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        aboutItem.target = self
        menu.addItem(aboutItem)

        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        quitItem.target = self
        menu.addItem(quitItem)
    }

    public func setStatus(_ status: Status) {
        currentStatus = status
        updateIcon(for: status)
        refreshMenuState()
    }

    public func setPermissionWarnings(accessibility: Bool, microphone: Bool, speech: Bool) {
        missingAccessibility = accessibility
        missingMicrophone = microphone
        missingSpeech = speech
        refreshMenuState()
    }

    public func setNotice(_ message: String?) {
        lastNotice = message
        refreshMenuState()
    }

    public func refreshMenuState() {
        let activeLang = settings.language
        let lockControls: Bool
        switch currentStatus {
        case .recording, .stopping, .refining:
            lockControls = true
        case .idle, .missingPermission:
            lockControls = false
        }

        for (lang, item) in languageMenuItems {
            item.state = (lang == activeLang) ? .on : .off
            item.isEnabled = !lockControls
        }

        let lang = settings.uiLanguage
        languageParent.title = L10n.t("menu_rec_lang", lang: lang)
        inboxParent.title = L10n.t("menu_inbox", lang: lang)
        settingsItem.title = L10n.t("menu_settings", lang: lang)
        checkUpdatesItem.title = L10n.t("menu_check_updates", lang: lang)
        aboutItem.title = L10n.t("menu_about", lang: lang)
        quitItem.title = L10n.t("menu_quit", lang: lang)

        llmEnableItem.state = settings.llmEnabled ? .on : .off
        llmEnableItem.title = L10n.t("menu_ai_refine", lang: lang)
        rebuildRecentMenu()

        accessibilityItem.isHidden = !missingAccessibility
        microphoneItem.isHidden = !missingMicrophone
        speechItem.isHidden = !missingSpeech

        if let notice = lastNotice, !notice.isEmpty {
            noticeMenuItem.title = notice
            noticeMenuItem.isHidden = false
        } else {
            noticeMenuItem.isHidden = true
        }

        let engineLabel: String
        switch settings.asrEngine {
        case .localWhisper where settings.isLocalWhisperReady:
            engineLabel = "Whisper Metal"
        case .whisperAPI where settings.isWhisperASRConfigured:
            let preset = ASRProviderPreset.detect(from: settings.asrBaseURL)
            switch preset {
            case .dashScope: engineLabel = "Qwen3-ASR"
            case .siliconFlow: engineLabel = "SenseVoice"
            case .groq: engineLabel = "Groq"
            case .localWhisper: engineLabel = "LAN Node"
            default: engineLabel = "Cloud ASR"
            }
        default:
            engineLabel = "Apple Speech"
        }

        let activeHotkey = settings.pushToTalkKey
        switch currentStatus {
        case .idle:
            statusMenuItem.title = "Hold \(activeHotkey.shortLabel) · \(engineLabel) (\(activeLang.shortLabel))"
        case .recording(let sessionLang):
            statusMenuItem.title = "Listening… (\(sessionLang.shortLabel))"
        case .stopping:
            statusMenuItem.title = "Transcribing…"
        case .refining:
            statusMenuItem.title = "Refining with AI…"
        case .missingPermission(let detail):
            statusMenuItem.title = detail
        }
    }

    private func updateIcon(for status: Status) {
        pulseTimer?.invalidate()
        pulseTimer = nil
        pulsePhase = false

        guard statusItem.button != nil else { return }

        switch status {
        case .idle:
            applySymbol("mic.fill", description: "VoiceInput", tint: nil)
        case .recording, .stopping:
            applySymbol("record.circle.fill", description: "Recording", tint: .systemRed)
            let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.pulsePhase.toggle()
                    let symbol = self.pulsePhase ? "waveform.circle.fill" : "record.circle.fill"
                    self.applySymbol(symbol, description: "Recording", tint: .systemRed)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            pulseTimer = timer
        case .refining:
            applySymbol("sparkles", description: "Refining", tint: .systemBlue)
        case .missingPermission:
            applySymbol("mic.slash", description: "Permission Required", tint: .systemOrange)
        }
    }

    private func applySymbol(_ symbolName: String, description: String, tint: NSColor?) {
        guard let button = statusItem.button,
              let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: description) else {
            return
        }
        if let tint = tint {
            let config = NSImage.SymbolConfiguration(paletteColors: [tint])
            let tinted = image.withSymbolConfiguration(config) ?? image
            tinted.isTemplate = false
            button.image = tinted
            button.contentTintColor = tint
        } else {
            image.isTemplate = true
            button.image = image
            button.contentTintColor = nil
        }
    }

    @objc private func handleOpenASRSettings() {
        onOpenASRSettings?()
    }

    @objc private func handleOpenInbox() {
        onOpenInbox?()
    }

    @objc private func handleCheckForUpdates() {
        onCheckForUpdates?()
    }

    @objc private func handleSelectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = RecognitionLanguage(rawValue: raw) else { return }
        settings.language = lang
        refreshMenuState()
        onSelectLanguage?(lang)
    }

    @objc private func handleToggleLLM() {
        let next = !settings.llmEnabled
        if next && !settings.isLLMConfigured {
            onOpenLLMSettings?()
            return
        }
        settings.llmEnabled = next
        refreshMenuState()
        onToggleLLM?(next)
    }

    @objc private func handleOpenAccessibility() {
        onOpenAccessibilitySettings?()
    }

    @objc private func handleOpenMicrophone() {
        onOpenMicrophoneSettings?()
    }

    @objc private func handleOpenSpeech() {
        onOpenSpeechSettings?()
    }

    @objc private func handleOpenAbout() {
        onOpenAbout?()
    }

    private func rebuildRecentMenu() {
        recentSubmenu.removeAllItems()
        let uiLang = settings.uiLanguage
        let recent = Array(DictationHistoryStore.shared.records.prefix(12))
        if recent.isEmpty {
            let empty = NSMenuItem(title: L10n.t("menu_empty", lang: uiLang), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentSubmenu.addItem(empty)
        } else {
            for record in recent {
                let snippet = record.text.count > 44 ? String(record.text.prefix(44)) + "…" : record.text
                let item = NSMenuItem(title: snippet, action: #selector(handleCopyRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = record.text
                item.toolTip = "\(record.engineLabel) · \(record.latencyMs) ms"
                recentSubmenu.addItem(item)
            }
        }

        let clipItems = Array(ClipboardHistoryStore.shared.records.prefix(8))
        if !clipItems.isEmpty {
            recentSubmenu.addItem(.separator())
            let header = NSMenuItem(title: L10n.t("menu_clipboard_header", lang: uiLang), action: nil, keyEquivalent: "")
            header.isEnabled = false
            recentSubmenu.addItem(header)
            for clip in clipItems {
                let snippet = clip.text.count > 44 ? String(clip.text.prefix(44)) + "…" : clip.text
                let item = NSMenuItem(title: snippet, action: #selector(handleCopyRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = clip.text
                item.toolTip = clip.sourceLabel
                recentSubmenu.addItem(item)
            }
        }

        recentSubmenu.addItem(.separator())
        let openInbox = NSMenuItem(title: L10n.t("menu_open_inbox", lang: uiLang), action: #selector(handleOpenInbox), keyEquivalent: "")
        openInbox.target = self
        recentSubmenu.addItem(openInbox)
    }

    @objc private func handleCopyRecent(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        setNotice("Copied recent dictation to clipboard")
    }

    @objc private func handleQuit() {
        onQuit?()
    }
}
