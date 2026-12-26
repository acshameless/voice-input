import AppKit
import Foundation

/// Curated OpenAI-compatible provider presets for 1-click setup.
public enum LLMProviderPreset: Int, CaseIterable {
    case gemini = 0
    case openAI = 1
    case deepSeek = 2
    case ollama = 3
    case custom = 4

    public var title: String {
        switch self {
        case .gemini: return "Google Gemini"
        case .openAI: return "OpenAI"
        case .deepSeek: return "DeepSeek"
        case .ollama: return "Ollama (Local)"
        case .custom: return "Custom (OpenAI Compatible)"
        }
    }

    public var baseURL: String? {
        switch self {
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openAI: return "https://api.openai.com/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .ollama: return "http://localhost:11434/v1"
        case .custom: return nil
        }
    }

    public var suggestedModels: [String] {
        switch self {
        case .gemini: return ["gemini-2.5-flash-lite", "gemini-2.5-flash", "gemini-2.0-flash"]
        case .openAI: return ["gpt-4o-mini", "gpt-4.1-nano", "gpt-4.1-mini"]
        case .deepSeek: return ["deepseek-flash", "deepseek-v4-flash", "deepseek-v4-pro"]
        case .ollama: return ["qwen2.5:3b", "qwen2.5:7b", "llama3.2:3b"]
        case .custom: return ["gpt-4o-mini"]
        }
    }

    public static func detect(from baseURL: String) -> LLMProviderPreset {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.contains("generativelanguage.googleapis.com") { return .gemini }
        if normalized.contains("api.openai.com") { return .openAI }
        if normalized.contains("api.deepseek.com") { return .deepSeek }
        if normalized.contains("localhost:11434") || normalized.contains("127.0.0.1:11434") { return .ollama }
        return .custom
    }
}

/// Custom NSWindow subclass that ensures reliable Cmd+A/C/V/X/Z/W handling in LSUIElement apps.
private final class EditableSettingsWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "a":
                if NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self) { return true }
            case "c":
                if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
            case "v":
                if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) { return true }
            case "x":
                if NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self) { return true }
            case "z":
                if NSApp.sendAction(Selector(("undo:")), to: nil, from: self) { return true }
            case "w":
                close()
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Native macOS Settings window following Apple HIG (Settings, Toggles › Switches, Grouped Form).
@MainActor
public final class LLMSettingsWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSComboBoxDelegate {
    public var onSettingsSaved: (() -> Void)?

    private let settings: AppSettings
    private let refiner: LLMRefining

    private let enableSwitch = NSSwitch()
    private let presetPopup = NSPopUpButton()
    private let baseURLField = NSTextField()
    private let secureAPIKeyField = NSSecureTextField()
    private let visibleAPIKeyField = NSTextField()
    private let revealKeyButton = NSButton()
    private let clearKeyButton = NSButton()
    private let modelComboBox = NSComboBox()
    private let progressSpinner = NSProgressIndicator()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let testButton = NSButton()
    private let saveButton = NSButton()

    private var isAPIKeyVisible = false
    private var activeTestTask: Task<Void, Never>?
    private var testGeneration: UInt64 = 0

    public init(settings: AppSettings = .shared, refiner: LLMRefining = LLMRefiner()) {
        self.settings = settings
        self.refiner = refiner

        let window = EditableSettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 536, height: 374),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "VoiceInput Settings"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()

        super.init(window: window)
        window.delegate = self
        setupUI()
        loadCurrentValues()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func showWindowAndFocus() {
        cancelInFlightTest()
        loadCurrentValues()
        statusLabel.stringValue = ""
        window?.center()

        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)

        let targetField: NSView = currentAPIKeyValue.isEmpty ? activeAPIKeyField : baseURLField
        window?.makeFirstResponder(targetField)
    }

    public func syncEnabledState() {
        enableSwitch.state = settings.llmEnabled ? .on : .off
    }

    public func windowWillClose(_ notification: Notification) {
        cancelInFlightTest()
    }

    public func controlTextDidChange(_ obj: Notification) {
        if activeTestTask != nil {
            cancelInFlightTest()
            statusLabel.stringValue = ""
        }
        if let field = obj.object as? NSTextField {
            if field === secureAPIKeyField {
                visibleAPIKeyField.stringValue = secureAPIKeyField.stringValue
            } else if field === visibleAPIKeyField {
                secureAPIKeyField.stringValue = visibleAPIKeyField.stringValue
            } else if field === baseURLField {
                let detected = LLMProviderPreset.detect(from: baseURLField.stringValue)
                if presetPopup.indexOfSelectedItem != detected.rawValue {
                    presetPopup.selectItem(at: detected.rawValue)
                }
            }
        }
    }

    public func comboBoxSelectionDidChange(_ notification: Notification) {
        if activeTestTask != nil {
            cancelInFlightTest()
            statusLabel.stringValue = ""
        }
    }

    private var activeAPIKeyField: NSTextField {
        isAPIKeyVisible ? visibleAPIKeyField : secureAPIKeyField
    }

    private var currentAPIKeyValue: String {
        activeAPIKeyField.stringValue
    }

    private func setAPIKeyValue(_ value: String) {
        secureAPIKeyField.stringValue = value
        visibleAPIKeyField.stringValue = value
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        // Header: App Icon + Title + Subtitle + Master NSSwitch (Apple HIG: Switches for primary feature toggles)
        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown

        let headerTitle = NSTextField(labelWithString: "LLM Refinement")
        headerTitle.font = NSFont.systemFont(ofSize: 15, weight: .semibold)

        let headerSubtitle = NSTextField(labelWithString: "Fix speech recognition typos using any OpenAI-compatible API.")
        headerSubtitle.font = NSFont.systemFont(ofSize: 12)
        headerSubtitle.textColor = .secondaryLabelColor

        enableSwitch.controlSize = .regular
        enableSwitch.target = self
        enableSwitch.action = #selector(handleToggleEnableSwitch)
        enableSwitch.setAccessibilityLabel("Enable LLM Refinement")

        // Native macOS System Settings Grouped Form Box
        let formCard = NSBox()
        formCard.boxType = .custom
        formCard.cornerRadius = 10
        formCard.borderWidth = 0.75
        formCard.borderColor = NSColor.separatorColor
        formCard.fillColor = NSColor.controlBackgroundColor
        formCard.contentViewMargins = .zero

        let presetLabel = makeRowLabel("Provider")
        presetPopup.addItems(withTitles: LLMProviderPreset.allCases.map(\.title))
        presetPopup.target = self
        presetPopup.action = #selector(handlePresetChanged)

        let baseURLLabel = makeRowLabel("API Base URL")
        baseURLField.placeholderString = AppSettings.defaultBaseURL
        baseURLField.usesSingleLineMode = true
        baseURLField.lineBreakMode = .byTruncatingTail
        baseURLField.isEditable = true
        baseURLField.isSelectable = true
        baseURLField.delegate = self

        let apiKeyLabel = makeRowLabel("API Key")
        secureAPIKeyField.placeholderString = "Paste API Key"
        secureAPIKeyField.usesSingleLineMode = true
        secureAPIKeyField.isEditable = true
        secureAPIKeyField.isSelectable = true
        secureAPIKeyField.delegate = self

        visibleAPIKeyField.placeholderString = "Paste API Key"
        visibleAPIKeyField.usesSingleLineMode = true
        visibleAPIKeyField.lineBreakMode = .byTruncatingTail
        visibleAPIKeyField.isEditable = true
        visibleAPIKeyField.isSelectable = true
        visibleAPIKeyField.isHidden = true
        visibleAPIKeyField.delegate = self

        revealKeyButton.bezelStyle = .rounded
        revealKeyButton.image = NSImage(systemSymbolName: "eye", accessibilityDescription: "Show API Key")
        revealKeyButton.toolTip = "Show or hide API Key"
        revealKeyButton.setAccessibilityLabel("Show API Key")
        revealKeyButton.target = self
        revealKeyButton.action = #selector(handleToggleRevealKey)

        clearKeyButton.bezelStyle = .rounded
        clearKeyButton.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "Clear API Key")
        clearKeyButton.toolTip = "Clear API Key"
        clearKeyButton.setAccessibilityLabel("Clear API Key")
        clearKeyButton.target = self
        clearKeyButton.action = #selector(handleClearKey)

        let modelLabel = makeRowLabel("Model")
        modelComboBox.placeholderString = AppSettings.defaultModel
        modelComboBox.usesDataSource = false
        modelComboBox.completes = true
        modelComboBox.isEditable = true
        modelComboBox.isSelectable = true
        modelComboBox.delegate = self

        let sep1 = makeRowSeparator()
        let sep2 = makeRowSeparator()
        let sep3 = makeRowSeparator()

        guard let cardContent = formCard.contentView else { return }
        let cardViews: [NSView] = [
            presetLabel, presetPopup, sep1,
            baseURLLabel, baseURLField, sep2,
            apiKeyLabel, secureAPIKeyField, visibleAPIKeyField, revealKeyButton, clearKeyButton, sep3,
            modelLabel, modelComboBox
        ]
        cardViews.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            cardContent.addSubview($0)
        }

        // Footer: Spinner + Status Label + Action Buttons
        progressSpinner.style = .spinning
        progressSpinner.controlSize = .small
        progressSpinner.isDisplayedWhenStopped = false

        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.isSelectable = true

        testButton.title = "Test Connection"
        testButton.bezelStyle = .rounded
        testButton.target = self
        testButton.action = #selector(handleTest)

        saveButton.title = "Save"
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(handleSave)

        let rootViews: [NSView] = [
            iconView, headerTitle, headerSubtitle, enableSwitch,
            formCard,
            progressSpinner, statusLabel, testButton, saveButton
        ]
        rootViews.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }

        NSLayoutConstraint.activate([
            // Header
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36),

            enableSwitch.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            enableSwitch.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            headerTitle.topAnchor.constraint(equalTo: iconView.topAnchor, constant: 1),
            headerTitle.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            headerTitle.trailingAnchor.constraint(lessThanOrEqualTo: enableSwitch.leadingAnchor, constant: -12),

            headerSubtitle.topAnchor.constraint(equalTo: headerTitle.bottomAnchor, constant: 2),
            headerSubtitle.leadingAnchor.constraint(equalTo: headerTitle.leadingAnchor),
            headerSubtitle.trailingAnchor.constraint(lessThanOrEqualTo: enableSwitch.leadingAnchor, constant: -12),

            // Grouped Form Card
            formCard.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 18),
            formCard.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            formCard.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            // Row 1: Provider
            presetLabel.topAnchor.constraint(equalTo: cardContent.topAnchor, constant: 15),
            presetLabel.leadingAnchor.constraint(equalTo: cardContent.leadingAnchor, constant: 14),
            presetLabel.widthAnchor.constraint(equalToConstant: 96),

            presetPopup.centerYAnchor.constraint(equalTo: presetLabel.centerYAnchor),
            presetPopup.leadingAnchor.constraint(equalTo: presetLabel.trailingAnchor, constant: 12),
            presetPopup.trailingAnchor.constraint(equalTo: cardContent.trailingAnchor, constant: -14),

            sep1.topAnchor.constraint(equalTo: presetLabel.bottomAnchor, constant: 14),
            sep1.leadingAnchor.constraint(equalTo: cardContent.leadingAnchor, constant: 14),
            sep1.trailingAnchor.constraint(equalTo: cardContent.trailingAnchor, constant: -14),
            sep1.heightAnchor.constraint(equalToConstant: 1),

            // Row 2: API Base URL
            baseURLLabel.topAnchor.constraint(equalTo: sep1.bottomAnchor, constant: 14),
            baseURLLabel.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            baseURLLabel.widthAnchor.constraint(equalTo: presetLabel.widthAnchor),

            baseURLField.centerYAnchor.constraint(equalTo: baseURLLabel.centerYAnchor),
            baseURLField.leadingAnchor.constraint(equalTo: presetPopup.leadingAnchor),
            baseURLField.trailingAnchor.constraint(equalTo: presetPopup.trailingAnchor),

            sep2.topAnchor.constraint(equalTo: baseURLLabel.bottomAnchor, constant: 14),
            sep2.leadingAnchor.constraint(equalTo: sep1.leadingAnchor),
            sep2.trailingAnchor.constraint(equalTo: sep1.trailingAnchor),
            sep2.heightAnchor.constraint(equalToConstant: 1),

            // Row 3: API Key
            apiKeyLabel.topAnchor.constraint(equalTo: sep2.bottomAnchor, constant: 14),
            apiKeyLabel.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            apiKeyLabel.widthAnchor.constraint(equalTo: presetLabel.widthAnchor),

            clearKeyButton.centerYAnchor.constraint(equalTo: apiKeyLabel.centerYAnchor),
            clearKeyButton.trailingAnchor.constraint(equalTo: presetPopup.trailingAnchor),
            clearKeyButton.widthAnchor.constraint(equalToConstant: 32),

            revealKeyButton.centerYAnchor.constraint(equalTo: apiKeyLabel.centerYAnchor),
            revealKeyButton.trailingAnchor.constraint(equalTo: clearKeyButton.leadingAnchor, constant: -6),
            revealKeyButton.widthAnchor.constraint(equalToConstant: 32),

            secureAPIKeyField.centerYAnchor.constraint(equalTo: apiKeyLabel.centerYAnchor),
            secureAPIKeyField.leadingAnchor.constraint(equalTo: presetPopup.leadingAnchor),
            secureAPIKeyField.trailingAnchor.constraint(equalTo: revealKeyButton.leadingAnchor, constant: -6),

            visibleAPIKeyField.centerYAnchor.constraint(equalTo: secureAPIKeyField.centerYAnchor),
            visibleAPIKeyField.leadingAnchor.constraint(equalTo: secureAPIKeyField.leadingAnchor),
            visibleAPIKeyField.trailingAnchor.constraint(equalTo: secureAPIKeyField.trailingAnchor),

            sep3.topAnchor.constraint(equalTo: apiKeyLabel.bottomAnchor, constant: 14),
            sep3.leadingAnchor.constraint(equalTo: sep1.leadingAnchor),
            sep3.trailingAnchor.constraint(equalTo: sep1.trailingAnchor),
            sep3.heightAnchor.constraint(equalToConstant: 1),

            // Row 4: Model
            modelLabel.topAnchor.constraint(equalTo: sep3.bottomAnchor, constant: 14),
            modelLabel.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            modelLabel.widthAnchor.constraint(equalTo: presetLabel.widthAnchor),
            modelLabel.bottomAnchor.constraint(equalTo: cardContent.bottomAnchor, constant: -15),

            modelComboBox.centerYAnchor.constraint(equalTo: modelLabel.centerYAnchor),
            modelComboBox.leadingAnchor.constraint(equalTo: presetPopup.leadingAnchor),
            modelComboBox.trailingAnchor.constraint(equalTo: presetPopup.trailingAnchor),

            // Status Row
            progressSpinner.topAnchor.constraint(equalTo: formCard.bottomAnchor, constant: 14),
            progressSpinner.leadingAnchor.constraint(equalTo: formCard.leadingAnchor),

            statusLabel.centerYAnchor.constraint(equalTo: progressSpinner.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: progressSpinner.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: formCard.trailingAnchor),

            // Action Buttons
            saveButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
            saveButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            saveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),

            testButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            testButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -10)
        ])
    }

    private func makeRowLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.alignment = .left
        label.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        label.textColor = .labelColor
        return label
    }

    private func makeRowSeparator() -> NSBox {
        let sep = NSBox()
        sep.boxType = .separator
        return sep
    }

    private func loadCurrentValues() {
        let currentURL = settings.llmBaseURL
        let preset = LLMProviderPreset.detect(from: currentURL)
        presetPopup.selectItem(at: preset.rawValue)

        baseURLField.stringValue = currentURL
        setAPIKeyValue(settings.llmAPIKey)
        populateModels(for: preset, selectedModel: settings.llmModel)
        enableSwitch.state = settings.llmEnabled ? .on : .off
    }

    private func populateModels(for preset: LLMProviderPreset, selectedModel: String) {
        modelComboBox.removeAllItems()
        modelComboBox.addItems(withObjectValues: preset.suggestedModels)
        modelComboBox.stringValue = selectedModel
    }

    private func cancelInFlightTest() {
        testGeneration &+= 1
        activeTestTask?.cancel()
        activeTestTask = nil
        progressSpinner.stopAnimation(nil)
        testButton.isEnabled = true
    }

    @objc private func handleToggleEnableSwitch() {
        let wantEnabled = (enableSwitch.state == .on)
        if wantEnabled {
            if !settings.isLLMConfigured {
                let keyValue = currentAPIKeyValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if keyValue.isEmpty {
                    enableSwitch.state = .off
                    statusLabel.textColor = .systemOrange
                    statusLabel.stringValue = "Enter an API Key to enable LLM Refinement."
                    window?.makeFirstResponder(activeAPIKeyField)
                    return
                }
                do {
                    try settings.saveLLMConfiguration(
                        baseURL: baseURLField.stringValue,
                        apiKey: keyValue,
                        model: modelComboBox.stringValue
                    )
                } catch {
                    enableSwitch.state = .off
                    statusLabel.textColor = .systemRed
                    statusLabel.stringValue = error.localizedDescription
                    return
                }
            }
            settings.llmEnabled = true
            statusLabel.textColor = .systemGreen
            statusLabel.stringValue = "LLM Refinement enabled."
        } else {
            settings.llmEnabled = false
            statusLabel.textColor = .secondaryLabelColor
            statusLabel.stringValue = "LLM Refinement disabled."
        }
        onSettingsSaved?()
    }

    @objc private func handlePresetChanged() {
        cancelInFlightTest()
        guard let preset = LLMProviderPreset(rawValue: presetPopup.indexOfSelectedItem) else { return }

        if let presetURL = preset.baseURL {
            baseURLField.stringValue = presetURL
        }
        let defaultModel = preset.suggestedModels.first ?? AppSettings.defaultModel
        populateModels(for: preset, selectedModel: defaultModel)

        if preset == .ollama && currentAPIKeyValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setAPIKeyValue("ollama")
        }

        statusLabel.textColor = .secondaryLabelColor
        if preset == .ollama {
            statusLabel.stringValue = "Ollama preset selected. Ensure Ollama is running locally."
        } else if preset != .custom {
            statusLabel.stringValue = "\(preset.title) preset selected. Paste your API Key and click Test Connection."
            window?.makeFirstResponder(activeAPIKeyField)
        } else {
            statusLabel.stringValue = ""
            window?.makeFirstResponder(baseURLField)
        }
    }

    @objc private func handleToggleRevealKey() {
        let currentValue = currentAPIKeyValue
        isAPIKeyVisible.toggle()
        setAPIKeyValue(currentValue)
        secureAPIKeyField.isHidden = isAPIKeyVisible
        visibleAPIKeyField.isHidden = !isAPIKeyVisible

        let iconName = isAPIKeyVisible ? "eye.slash" : "eye"
        revealKeyButton.image = NSImage(systemSymbolName: iconName, accessibilityDescription: isAPIKeyVisible ? "Hide API Key" : "Show API Key")
        revealKeyButton.setAccessibilityLabel(isAPIKeyVisible ? "Hide API Key" : "Show API Key")
        window?.makeFirstResponder(activeAPIKeyField)
    }

    @objc private func handleClearKey() {
        cancelInFlightTest()
        setAPIKeyValue("")
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "API Key cleared. Click Save to remove it from Keychain."
        window?.makeFirstResponder(activeAPIKeyField)
    }

    @objc private func handleSave() {
        cancelInFlightTest()

        let keyValue = currentAPIKeyValue
        do {
            try settings.saveLLMConfiguration(
                baseURL: baseURLField.stringValue,
                apiKey: keyValue,
                model: modelComboBox.stringValue
            )
        } catch {
            statusLabel.textColor = .systemRed
            statusLabel.stringValue = error.localizedDescription
            return
        }

        let wantEnabled = (enableSwitch.state == .on) && settings.isLLMConfigured
        settings.llmEnabled = wantEnabled
        enableSwitch.state = wantEnabled ? .on : .off

        statusLabel.textColor = .systemGreen
        if settings.llmAPIKey.isEmpty {
            statusLabel.stringValue = "Saved (API Key removed from Keychain)."
        } else if wantEnabled {
            statusLabel.stringValue = "Settings saved and LLM Refinement enabled."
        } else {
            statusLabel.stringValue = "Settings saved."
        }
        onSettingsSaved?()
    }

    @objc private func handleTest() {
        guard activeTestTask == nil else { return }

        let config = LLMConfiguration(
            baseURL: baseURLField.stringValue,
            apiKey: currentAPIKeyValue,
            model: modelComboBox.stringValue
        )

        testGeneration &+= 1
        let capturedGeneration = testGeneration
        testButton.isEnabled = false
        progressSpinner.startAnimation(nil)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "Testing connection…"

        activeTestTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer {
                if self.testGeneration == capturedGeneration {
                    self.activeTestTask = nil
                    self.progressSpinner.stopAnimation(nil)
                    self.testButton.isEnabled = true
                }
            }

            do {
                let result = try await self.refiner.testConnection(configuration: config)
                guard !Task.isCancelled, self.testGeneration == capturedGeneration else { return }
                self.statusLabel.textColor = .systemGreen
                self.statusLabel.stringValue = "Connected. Sample output: \(result)"
                // Auto-enable switch on verified connection
                self.enableSwitch.state = .on
            } catch {
                guard !Task.isCancelled, self.testGeneration == capturedGeneration else { return }
                self.statusLabel.textColor = .systemRed
                self.statusLabel.stringValue = error.localizedDescription
            }
        }
    }
}
