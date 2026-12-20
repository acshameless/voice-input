import AppKit
import Foundation

@MainActor
public final class MenuBarController: NSObject {
    public enum Status {
        case idle
        case recording
        case refining
        case missingAccessibility
    }

    public var onSelectLanguage: ((RecognitionLanguage) -> Void)?
    public var onToggleLLM: ((Bool) -> Void)?
    public var onOpenLLMSettings: (() -> Void)?
    public var onRequestPermissions: (() -> Void)?
    public var onQuit: (() -> Void)?

    private let settings: AppSettings
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private let statusMenuItem = NSMenuItem(title: "Hold Fn to Dictate", action: nil, keyEquivalent: "")
    private let permissionWarningItem = NSMenuItem(title: "Grant Accessibility Permission...", action: #selector(handleRequestPermissions), keyEquivalent: "")
    private var languageMenuItems: [RecognitionLanguage: NSMenuItem] = [:]
    private let llmEnableItem = NSMenuItem(title: "Enable LLM Refinement", action: #selector(handleToggleLLM), keyEquivalent: "")

    private var currentStatus: Status = .idle

    public init(settings: AppSettings = .shared) {
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusItem()
        buildMenu()
        refreshMenuState()
    }

    private func configureStatusItem() {
        updateIcon(for: .idle)
        statusItem.menu = menu
    }

    private func buildMenu() {
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        permissionWarningItem.target = self
        permissionWarningItem.isHidden = true
        menu.addItem(permissionWarningItem)

        menu.addItem(.separator())

        // Language submenu
        let languageParent = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        let languageSubmenu = NSMenu(title: "Language")
        for lang in RecognitionLanguage.allCases {
            let item = NSMenuItem(title: lang.displayName, action: #selector(handleSelectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lang.rawValue
            languageSubmenu.addItem(item)
            languageMenuItems[lang] = item
        }
        languageParent.submenu = languageSubmenu
        menu.addItem(languageParent)

        // LLM Refinement submenu
        let llmParent = NSMenuItem(title: "LLM Refinement", action: nil, keyEquivalent: "")
        let llmSubmenu = NSMenu(title: "LLM Refinement")

        llmEnableItem.target = self
        llmSubmenu.addItem(llmEnableItem)
        llmSubmenu.addItem(.separator())

        let llmSettingsItem = NSMenuItem(title: "Settings...", action: #selector(handleOpenLLMSettings), keyEquivalent: ",")
        llmSettingsItem.target = self
        llmSubmenu.addItem(llmSettingsItem)

        llmParent.submenu = llmSubmenu
        menu.addItem(llmParent)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit VoiceInput", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    public func setStatus(_ status: Status) {
        currentStatus = status
        updateIcon(for: status)
        refreshMenuState()
    }

    public func refreshMenuState() {
        let activeLang = settings.language
        for (lang, item) in languageMenuItems {
            item.state = (lang == activeLang) ? .on : .off
        }

        llmEnableItem.state = settings.llmEnabled ? .on : .off
        if settings.llmEnabled && !settings.isLLMConfigured {
            llmEnableItem.title = "Enable LLM Refinement (Not Configured)"
        } else {
            llmEnableItem.title = "Enable LLM Refinement"
        }

        switch currentStatus {
        case .idle:
            statusMenuItem.title = "Hold Fn to Dictate • \(activeLang.shortLabel)"
            permissionWarningItem.isHidden = true
        case .recording:
            statusMenuItem.title = "Recording... (\(activeLang.shortLabel))"
            permissionWarningItem.isHidden = true
        case .refining:
            statusMenuItem.title = "Refining with LLM..."
            permissionWarningItem.isHidden = true
        case .missingAccessibility:
            statusMenuItem.title = "Accessibility Permission Needed"
            permissionWarningItem.isHidden = false
        }
    }

    private func updateIcon(for status: Status) {
        guard let button = statusItem.button else { return }
        let symbolName: String
        let description: String

        switch status {
        case .idle:
            symbolName = "mic.fill"
            description = "VoiceInput"
        case .recording:
            symbolName = "waveform"
            description = "Recording"
        case .refining:
            symbolName = "sparkles"
            description = "Refining"
        case .missingAccessibility:
            symbolName = "mic.slash"
            description = "Permission Required"
        }

        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: description) {
            image.isTemplate = true
            button.image = image
        }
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
        settings.llmEnabled = next
        refreshMenuState()
        onToggleLLM?(next)
    }

    @objc private func handleOpenLLMSettings() {
        onOpenLLMSettings?()
    }

    @objc private func handleRequestPermissions() {
        onRequestPermissions?()
    }

    @objc private func handleQuit() {
        onQuit?()
    }
}
