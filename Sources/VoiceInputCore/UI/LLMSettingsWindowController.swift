import AppKit
import Foundation

/// Curated OpenAI-compatible LLM provider presets for 1-click setup.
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

/// Native 2-pane macOS Settings window (Speech Engine | LLM Refinement) following Apple HIG.
@MainActor
public final class LLMSettingsWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSComboBoxDelegate {
    public enum Pane: Int {
        case speech = 0
        case llm = 1
    }

    public var onSettingsSaved: (() -> Void)?

    private let settings: AppSettings
    private let refiner: LLMRefining

    // Pane switcher
    private let paneControl = NSSegmentedControl(labels: ["Speech Engine", "LLM Refinement"], trackingMode: .selectOne, target: nil, action: nil)
    private let speechContainer = NSView()
    private let llmContainer = NSView()

    // Speech Engine pane controls
    private let asrEnginePopup = NSPopUpButton()
    private let asrFormCard = NSBox()
    private let asrPresetPopup = NSPopUpButton()
    private let asrBaseURLField = NSTextField()
    private let asrSecureKeyField = NSSecureTextField()
    private let asrVisibleKeyField = NSTextField()
    private let asrRevealKeyButton = NSButton()
    private let asrClearKeyButton = NSButton()
    private let asrModelComboBox = NSComboBox()
    private let asrStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let asrSaveButton = NSButton()
    private var isASRKeyVisible = false

    // LLM Refinement pane controls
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
            contentRect: NSRect(x: 0, y: 0, width: 548, height: 422),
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

    public func showWindowAndFocus(pane: Pane = .llm) {
        cancelInFlightTest()
        loadCurrentValues()
        statusLabel.stringValue = ""
        asrStatusLabel.stringValue = ""
        selectPane(pane)
        window?.center()

        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)

        switch pane {
        case .speech:
            if settings.asrEngine == .whisperAPI && currentASRKeyValue.isEmpty {
                window?.makeFirstResponder(activeASRKeyField)
            }
        case .llm:
            let targetField: NSView = currentAPIKeyValue.isEmpty ? activeAPIKeyField : baseURLField
            window?.makeFirstResponder(targetField)
        }
    }

    public func syncEnabledState() {
        enableSwitch.state = settings.llmEnabled ? .on : .off
        asrEnginePopup.selectItem(at: settings.asrEngine == .appleSpeech ? 0 : 1)
        updateASRFormState()
    }

    public func windowWillClose(_ notification: Notification) {
        cancelInFlightTest()
    }

    public func controlTextDidChange(_ obj: Notification) {
        if activeTestTask != nil {
            cancelInFlightTest()
            statusLabel.stringValue = ""
        }
        guard let field = obj.object as? NSTextField else { return }
        if field === secureAPIKeyField {
            visibleAPIKeyField.stringValue = secureAPIKeyField.stringValue
        } else if field === visibleAPIKeyField {
            secureAPIKeyField.stringValue = visibleAPIKeyField.stringValue
        } else if field === baseURLField {
            let detected = LLMProviderPreset.detect(from: baseURLField.stringValue)
            if presetPopup.indexOfSelectedItem != detected.rawValue {
                presetPopup.selectItem(at: detected.rawValue)
            }
        } else if field === asrSecureKeyField {
            asrVisibleKeyField.stringValue = asrSecureKeyField.stringValue
        } else if field === asrVisibleKeyField {
            asrSecureKeyField.stringValue = asrVisibleKeyField.stringValue
        } else if field === asrBaseURLField {
            let detected = ASRProviderPreset.detect(from: asrBaseURLField.stringValue)
            if asrPresetPopup.indexOfSelectedItem != detected.rawValue {
                asrPresetPopup.selectItem(at: detected.rawValue)
            }
        }
    }

    public func comboBoxSelectionDidChange(_ notification: Notification) {
        if activeTestTask != nil {
            cancelInFlightTest()
            statusLabel.stringValue = ""
        }
    }

    // MARK: - Helpers

    private var activeAPIKeyField: NSTextField { isAPIKeyVisible ? visibleAPIKeyField : secureAPIKeyField }
    private var currentAPIKeyValue: String { activeAPIKeyField.stringValue }
    private func setAPIKeyValue(_ value: String) {
        secureAPIKeyField.stringValue = value
        visibleAPIKeyField.stringValue = value
    }

    private var activeASRKeyField: NSTextField { isASRKeyVisible ? asrVisibleKeyField : asrSecureKeyField }
    private var currentASRKeyValue: String { activeASRKeyField.stringValue }
    private func setASRKeyValue(_ value: String) {
        asrSecureKeyField.stringValue = value
        asrVisibleKeyField.stringValue = value
    }

    // MARK: - UI Construction

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        paneControl.segmentStyle = .automatic
        paneControl.target = self
        paneControl.action = #selector(handlePaneChanged)

        let topDivider = makeRowSeparator()

        [paneControl, topDivider, speechContainer, llmContainer].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }

        NSLayoutConstraint.activate([
            paneControl.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            paneControl.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),

            topDivider.topAnchor.constraint(equalTo: paneControl.bottomAnchor, constant: 12),
            topDivider.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),

            speechContainer.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            speechContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            speechContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            speechContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            llmContainer.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            llmContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            llmContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            llmContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])

        setupSpeechPane()
        setupLLMPane()
        selectPane(.llm)
    }

    private func setupSpeechPane() {
        let headerTitle = NSTextField(labelWithString: "Speech Recognition Engine")
        headerTitle.font = NSFont.systemFont(ofSize: 15, weight: .semibold)

        let headerSubtitle = NSTextField(wrappingLabelWithString: "Apple Speech is instant for one language. Use Multilingual ASR (Whisper / SenseVoice) to mix Chinese, English, Japanese, and Korean in one sentence.")
        headerSubtitle.font = NSFont.systemFont(ofSize: 12)
        headerSubtitle.textColor = .secondaryLabelColor

        let engineLabel = makeRowLabel("Engine")
        asrEnginePopup.addItems(withTitles: ASREngine.allCases.map(\.displayName))
        asrEnginePopup.target = self
        asrEnginePopup.action = #selector(handleASREngineChanged)

        configureGroupedCard(asrFormCard)
        guard let cardContent = asrFormCard.contentView else { return }

        let presetLabel = makeRowLabel("Provider")
        asrPresetPopup.addItems(withTitles: ASRProviderPreset.allCases.map(\.title))
        asrPresetPopup.target = self
        asrPresetPopup.action = #selector(handleASRPresetChanged)

        let urlLabel = makeRowLabel("API Base URL")
        asrBaseURLField.placeholderString = AppSettings.defaultASRBaseURL
        asrBaseURLField.usesSingleLineMode = true
        asrBaseURLField.lineBreakMode = .byTruncatingTail
        asrBaseURLField.delegate = self

        let keyLabel = makeRowLabel("API Key")
        asrSecureKeyField.placeholderString = "Paste ASR API Key (e.g. Groq / SiliconFlow / OpenAI)"
        asrSecureKeyField.usesSingleLineMode = true
        asrSecureKeyField.delegate = self

        asrVisibleKeyField.placeholderString = "Paste ASR API Key (e.g. Groq / SiliconFlow / OpenAI)"
        asrVisibleKeyField.usesSingleLineMode = true
        asrVisibleKeyField.lineBreakMode = .byTruncatingTail
        asrVisibleKeyField.isHidden = true
        asrVisibleKeyField.delegate = self

        asrRevealKeyButton.bezelStyle = .rounded
        asrRevealKeyButton.image = NSImage(systemSymbolName: "eye", accessibilityDescription: "Show API Key")
        asrRevealKeyButton.toolTip = "Show or hide API Key"
        asrRevealKeyButton.target = self
        asrRevealKeyButton.action = #selector(handleToggleASRRevealKey)

        asrClearKeyButton.bezelStyle = .rounded
        asrClearKeyButton.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "Clear API Key")
        asrClearKeyButton.toolTip = "Clear API Key"
        asrClearKeyButton.target = self
        asrClearKeyButton.action = #selector(handleClearASRKey)

        let modelLabel = makeRowLabel("Model")
        asrModelComboBox.placeholderString = AppSettings.defaultASRModel
        asrModelComboBox.usesDataSource = false
        asrModelComboBox.completes = true
        asrModelComboBox.isEditable = true
        asrModelComboBox.delegate = self

        let s1 = makeRowSeparator()
        let s2 = makeRowSeparator()
        let s3 = makeRowSeparator()

        let cardViews: [NSView] = [
            presetLabel, asrPresetPopup, s1,
            urlLabel, asrBaseURLField, s2,
            keyLabel, asrSecureKeyField, asrVisibleKeyField, asrRevealKeyButton, asrClearKeyButton, s3,
            modelLabel, asrModelComboBox
        ]
        cardViews.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            cardContent.addSubview($0)
        }

        asrStatusLabel.font = NSFont.systemFont(ofSize: 12)
        asrStatusLabel.textColor = .secondaryLabelColor
        asrStatusLabel.maximumNumberOfLines = 2
        asrStatusLabel.isSelectable = true

        asrSaveButton.title = "Save"
        asrSaveButton.bezelStyle = .rounded
        asrSaveButton.target = self
        asrSaveButton.action = #selector(handleSaveASR)

        let rootViews: [NSView] = [
            headerTitle, headerSubtitle,
            engineLabel, asrEnginePopup,
            asrFormCard, asrStatusLabel, asrSaveButton
        ]
        rootViews.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            speechContainer.addSubview($0)
        }

        NSLayoutConstraint.activate([
            headerTitle.topAnchor.constraint(equalTo: speechContainer.topAnchor, constant: 16),
            headerTitle.leadingAnchor.constraint(equalTo: speechContainer.leadingAnchor, constant: 20),
            headerTitle.trailingAnchor.constraint(equalTo: speechContainer.trailingAnchor, constant: -20),

            headerSubtitle.topAnchor.constraint(equalTo: headerTitle.bottomAnchor, constant: 4),
            headerSubtitle.leadingAnchor.constraint(equalTo: headerTitle.leadingAnchor),
            headerSubtitle.trailingAnchor.constraint(equalTo: headerTitle.trailingAnchor),

            engineLabel.topAnchor.constraint(equalTo: headerSubtitle.bottomAnchor, constant: 16),
            engineLabel.leadingAnchor.constraint(equalTo: headerTitle.leadingAnchor),
            engineLabel.widthAnchor.constraint(equalToConstant: 96),

            asrEnginePopup.centerYAnchor.constraint(equalTo: engineLabel.centerYAnchor),
            asrEnginePopup.leadingAnchor.constraint(equalTo: engineLabel.trailingAnchor, constant: 12),
            asrEnginePopup.trailingAnchor.constraint(equalTo: headerTitle.trailingAnchor),

            asrFormCard.topAnchor.constraint(equalTo: engineLabel.bottomAnchor, constant: 14),
            asrFormCard.leadingAnchor.constraint(equalTo: headerTitle.leadingAnchor),
            asrFormCard.trailingAnchor.constraint(equalTo: headerTitle.trailingAnchor),

            presetLabel.topAnchor.constraint(equalTo: cardContent.topAnchor, constant: 13),
            presetLabel.leadingAnchor.constraint(equalTo: cardContent.leadingAnchor, constant: 14),
            presetLabel.widthAnchor.constraint(equalToConstant: 96),

            asrPresetPopup.centerYAnchor.constraint(equalTo: presetLabel.centerYAnchor),
            asrPresetPopup.leadingAnchor.constraint(equalTo: presetLabel.trailingAnchor, constant: 12),
            asrPresetPopup.trailingAnchor.constraint(equalTo: cardContent.trailingAnchor, constant: -14),

            s1.topAnchor.constraint(equalTo: presetLabel.bottomAnchor, constant: 12),
            s1.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            s1.trailingAnchor.constraint(equalTo: asrPresetPopup.trailingAnchor),
            s1.heightAnchor.constraint(equalToConstant: 1),

            urlLabel.topAnchor.constraint(equalTo: s1.bottomAnchor, constant: 12),
            urlLabel.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            urlLabel.widthAnchor.constraint(equalTo: presetLabel.widthAnchor),

            asrBaseURLField.centerYAnchor.constraint(equalTo: urlLabel.centerYAnchor),
            asrBaseURLField.leadingAnchor.constraint(equalTo: asrPresetPopup.leadingAnchor),
            asrBaseURLField.trailingAnchor.constraint(equalTo: asrPresetPopup.trailingAnchor),

            s2.topAnchor.constraint(equalTo: urlLabel.bottomAnchor, constant: 12),
            s2.leadingAnchor.constraint(equalTo: s1.leadingAnchor),
            s2.trailingAnchor.constraint(equalTo: s1.trailingAnchor),
            s2.heightAnchor.constraint(equalToConstant: 1),

            keyLabel.topAnchor.constraint(equalTo: s2.bottomAnchor, constant: 12),
            keyLabel.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            keyLabel.widthAnchor.constraint(equalTo: presetLabel.widthAnchor),

            asrClearKeyButton.centerYAnchor.constraint(equalTo: keyLabel.centerYAnchor),
            asrClearKeyButton.trailingAnchor.constraint(equalTo: asrPresetPopup.trailingAnchor),
            asrClearKeyButton.widthAnchor.constraint(equalToConstant: 32),

            asrRevealKeyButton.centerYAnchor.constraint(equalTo: keyLabel.centerYAnchor),
            asrRevealKeyButton.trailingAnchor.constraint(equalTo: asrClearKeyButton.leadingAnchor, constant: -6),
            asrRevealKeyButton.widthAnchor.constraint(equalToConstant: 32),

            asrSecureKeyField.centerYAnchor.constraint(equalTo: keyLabel.centerYAnchor),
            asrSecureKeyField.leadingAnchor.constraint(equalTo: asrPresetPopup.leadingAnchor),
            asrSecureKeyField.trailingAnchor.constraint(equalTo: asrRevealKeyButton.leadingAnchor, constant: -6),

            asrVisibleKeyField.centerYAnchor.constraint(equalTo: asrSecureKeyField.centerYAnchor),
            asrVisibleKeyField.leadingAnchor.constraint(equalTo: asrSecureKeyField.leadingAnchor),
            asrVisibleKeyField.trailingAnchor.constraint(equalTo: asrSecureKeyField.trailingAnchor),

            s3.topAnchor.constraint(equalTo: keyLabel.bottomAnchor, constant: 12),
            s3.leadingAnchor.constraint(equalTo: s1.leadingAnchor),
            s3.trailingAnchor.constraint(equalTo: s1.trailingAnchor),
            s3.heightAnchor.constraint(equalToConstant: 1),

            modelLabel.topAnchor.constraint(equalTo: s3.bottomAnchor, constant: 12),
            modelLabel.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            modelLabel.widthAnchor.constraint(equalTo: presetLabel.widthAnchor),
            modelLabel.bottomAnchor.constraint(equalTo: cardContent.bottomAnchor, constant: -13),

            asrModelComboBox.centerYAnchor.constraint(equalTo: modelLabel.centerYAnchor),
            asrModelComboBox.leadingAnchor.constraint(equalTo: asrPresetPopup.leadingAnchor),
            asrModelComboBox.trailingAnchor.constraint(equalTo: asrPresetPopup.trailingAnchor),

            asrStatusLabel.topAnchor.constraint(equalTo: asrFormCard.bottomAnchor, constant: 12),
            asrStatusLabel.leadingAnchor.constraint(equalTo: headerTitle.leadingAnchor),
            asrStatusLabel.trailingAnchor.constraint(equalTo: asrSaveButton.leadingAnchor, constant: -12),

            asrSaveButton.bottomAnchor.constraint(equalTo: speechContainer.bottomAnchor, constant: -16),
            asrSaveButton.trailingAnchor.constraint(equalTo: speechContainer.trailingAnchor, constant: -20),
            asrSaveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 80)
        ])
    }

    private func setupLLMPane() {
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

        let formCard = NSBox()
        configureGroupedCard(formCard)
        guard let cardContent = formCard.contentView else { return }

        let presetLabel = makeRowLabel("Provider")
        presetPopup.addItems(withTitles: LLMProviderPreset.allCases.map(\.title))
        presetPopup.target = self
        presetPopup.action = #selector(handlePresetChanged)

        let baseURLLabel = makeRowLabel("API Base URL")
        baseURLField.placeholderString = AppSettings.defaultBaseURL
        baseURLField.usesSingleLineMode = true
        baseURLField.lineBreakMode = .byTruncatingTail
        baseURLField.delegate = self

        let apiKeyLabel = makeRowLabel("API Key")
        secureAPIKeyField.placeholderString = "Paste API Key"
        secureAPIKeyField.usesSingleLineMode = true
        secureAPIKeyField.delegate = self

        visibleAPIKeyField.placeholderString = "Paste API Key"
        visibleAPIKeyField.usesSingleLineMode = true
        visibleAPIKeyField.lineBreakMode = .byTruncatingTail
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
        modelComboBox.delegate = self

        let sep1 = makeRowSeparator()
        let sep2 = makeRowSeparator()
        let sep3 = makeRowSeparator()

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
            llmContainer.addSubview($0)
        }

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: llmContainer.topAnchor, constant: 16),
            iconView.leadingAnchor.constraint(equalTo: llmContainer.leadingAnchor, constant: 20),
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36),

            enableSwitch.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            enableSwitch.trailingAnchor.constraint(equalTo: llmContainer.trailingAnchor, constant: -20),

            headerTitle.topAnchor.constraint(equalTo: iconView.topAnchor, constant: 1),
            headerTitle.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            headerTitle.trailingAnchor.constraint(lessThanOrEqualTo: enableSwitch.leadingAnchor, constant: -12),

            headerSubtitle.topAnchor.constraint(equalTo: headerTitle.bottomAnchor, constant: 2),
            headerSubtitle.leadingAnchor.constraint(equalTo: headerTitle.leadingAnchor),
            headerSubtitle.trailingAnchor.constraint(lessThanOrEqualTo: enableSwitch.leadingAnchor, constant: -12),

            formCard.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 16),
            formCard.leadingAnchor.constraint(equalTo: llmContainer.leadingAnchor, constant: 20),
            formCard.trailingAnchor.constraint(equalTo: llmContainer.trailingAnchor, constant: -20),

            presetLabel.topAnchor.constraint(equalTo: cardContent.topAnchor, constant: 14),
            presetLabel.leadingAnchor.constraint(equalTo: cardContent.leadingAnchor, constant: 14),
            presetLabel.widthAnchor.constraint(equalToConstant: 96),

            presetPopup.centerYAnchor.constraint(equalTo: presetLabel.centerYAnchor),
            presetPopup.leadingAnchor.constraint(equalTo: presetLabel.trailingAnchor, constant: 12),
            presetPopup.trailingAnchor.constraint(equalTo: cardContent.trailingAnchor, constant: -14),

            sep1.topAnchor.constraint(equalTo: presetLabel.bottomAnchor, constant: 13),
            sep1.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            sep1.trailingAnchor.constraint(equalTo: presetPopup.trailingAnchor),
            sep1.heightAnchor.constraint(equalToConstant: 1),

            baseURLLabel.topAnchor.constraint(equalTo: sep1.bottomAnchor, constant: 13),
            baseURLLabel.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            baseURLLabel.widthAnchor.constraint(equalTo: presetLabel.widthAnchor),

            baseURLField.centerYAnchor.constraint(equalTo: baseURLLabel.centerYAnchor),
            baseURLField.leadingAnchor.constraint(equalTo: presetPopup.leadingAnchor),
            baseURLField.trailingAnchor.constraint(equalTo: presetPopup.trailingAnchor),

            sep2.topAnchor.constraint(equalTo: baseURLLabel.bottomAnchor, constant: 13),
            sep2.leadingAnchor.constraint(equalTo: sep1.leadingAnchor),
            sep2.trailingAnchor.constraint(equalTo: sep1.trailingAnchor),
            sep2.heightAnchor.constraint(equalToConstant: 1),

            apiKeyLabel.topAnchor.constraint(equalTo: sep2.bottomAnchor, constant: 13),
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

            sep3.topAnchor.constraint(equalTo: apiKeyLabel.bottomAnchor, constant: 13),
            sep3.leadingAnchor.constraint(equalTo: sep1.leadingAnchor),
            sep3.trailingAnchor.constraint(equalTo: sep1.trailingAnchor),
            sep3.heightAnchor.constraint(equalToConstant: 1),

            modelLabel.topAnchor.constraint(equalTo: sep3.bottomAnchor, constant: 13),
            modelLabel.leadingAnchor.constraint(equalTo: presetLabel.leadingAnchor),
            modelLabel.widthAnchor.constraint(equalTo: presetLabel.widthAnchor),
            modelLabel.bottomAnchor.constraint(equalTo: cardContent.bottomAnchor, constant: -14),

            modelComboBox.centerYAnchor.constraint(equalTo: modelLabel.centerYAnchor),
            modelComboBox.leadingAnchor.constraint(equalTo: presetPopup.leadingAnchor),
            modelComboBox.trailingAnchor.constraint(equalTo: presetPopup.trailingAnchor),

            progressSpinner.topAnchor.constraint(equalTo: formCard.bottomAnchor, constant: 14),
            progressSpinner.leadingAnchor.constraint(equalTo: formCard.leadingAnchor),

            statusLabel.centerYAnchor.constraint(equalTo: progressSpinner.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: progressSpinner.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: formCard.trailingAnchor),

            saveButton.bottomAnchor.constraint(equalTo: llmContainer.bottomAnchor, constant: -16),
            saveButton.trailingAnchor.constraint(equalTo: llmContainer.trailingAnchor, constant: -20),
            saveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),

            testButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            testButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -10)
        ])
    }

    private func configureGroupedCard(_ box: NSBox) {
        box.boxType = .custom
        box.cornerRadius = 10
        box.borderWidth = 0.75
        box.borderColor = NSColor.separatorColor
        box.fillColor = NSColor.controlBackgroundColor
        box.contentViewMargins = .zero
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

    private func selectPane(_ pane: Pane) {
        paneControl.selectedSegment = pane.rawValue
        speechContainer.isHidden = (pane != .speech)
        llmContainer.isHidden = (pane != .llm)
    }

    private func loadCurrentValues() {
        // Speech Engine values
        asrEnginePopup.selectItem(at: settings.asrEngine == .appleSpeech ? 0 : 1)
        let asrURL = settings.asrBaseURL
        let asrPreset = ASRProviderPreset.detect(from: asrURL)
        asrPresetPopup.selectItem(at: asrPreset.rawValue)
        asrBaseURLField.stringValue = asrURL
        setASRKeyValue(settings.asrAPIKey)
        asrModelComboBox.removeAllItems()
        asrModelComboBox.addItems(withObjectValues: asrPreset.suggestedModels)
        asrModelComboBox.stringValue = settings.asrModel
        updateASRFormState()

        // LLM values
        let currentURL = settings.llmBaseURL
        let preset = LLMProviderPreset.detect(from: currentURL)
        presetPopup.selectItem(at: preset.rawValue)
        baseURLField.stringValue = currentURL
        setAPIKeyValue(settings.llmAPIKey)
        populateModels(for: preset, selectedModel: settings.llmModel)
        enableSwitch.state = settings.llmEnabled ? .on : .off
    }

    private func updateASRFormState() {
        let isWhisper = (asrEnginePopup.indexOfSelectedItem == 1)
        asrFormCard.alphaValue = isWhisper ? 1.0 : 0.45
        asrPresetPopup.isEnabled = isWhisper
        asrBaseURLField.isEnabled = isWhisper
        asrSecureKeyField.isEnabled = isWhisper
        asrVisibleKeyField.isEnabled = isWhisper
        asrRevealKeyButton.isEnabled = isWhisper
        asrClearKeyButton.isEnabled = isWhisper
        asrModelComboBox.isEnabled = isWhisper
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

    // MARK: - Actions (Pane & Speech Engine)

    @objc private func handlePaneChanged() {
        let pane = Pane(rawValue: paneControl.selectedSegment) ?? .llm
        selectPane(pane)
    }

    @objc private func handleASREngineChanged() {
        updateASRFormState()
        let isWhisper = (asrEnginePopup.indexOfSelectedItem == 1)
        if !isWhisper {
            settings.asrEngine = .appleSpeech
            asrStatusLabel.textColor = .secondaryLabelColor
            asrStatusLabel.stringValue = "Switched to Apple Speech (Built-in)."
            onSettingsSaved?()
        } else {
            asrStatusLabel.textColor = .secondaryLabelColor
            asrStatusLabel.stringValue = "Configure a Whisper or SenseVoice endpoint and click Save."
            if currentASRKeyValue.isEmpty {
                window?.makeFirstResponder(activeASRKeyField)
            }
        }
    }

    @objc private func handleASRPresetChanged() {
        guard let preset = ASRProviderPreset(rawValue: asrPresetPopup.indexOfSelectedItem) else { return }
        if let url = preset.baseURL {
            asrBaseURLField.stringValue = url
        }
        asrModelComboBox.removeAllItems()
        asrModelComboBox.addItems(withObjectValues: preset.suggestedModels)
        asrModelComboBox.stringValue = preset.suggestedModels.first ?? AppSettings.defaultASRModel
        if preset == .localWhisper && currentASRKeyValue.isEmpty {
            setASRKeyValue("local")
        }
        asrStatusLabel.textColor = .secondaryLabelColor
        asrStatusLabel.stringValue = "\(preset.title) preset selected. Paste API Key and click Save."
        window?.makeFirstResponder(activeASRKeyField)
    }

    @objc private func handleToggleASRRevealKey() {
        let value = currentASRKeyValue
        isASRKeyVisible.toggle()
        setASRKeyValue(value)
        asrSecureKeyField.isHidden = isASRKeyVisible
        asrVisibleKeyField.isHidden = !isASRKeyVisible
        let icon = isASRKeyVisible ? "eye.slash" : "eye"
        asrRevealKeyButton.image = NSImage(systemSymbolName: icon, accessibilityDescription: "Toggle API Key")
        window?.makeFirstResponder(activeASRKeyField)
    }

    @objc private func handleClearASRKey() {
        setASRKeyValue("")
        asrStatusLabel.textColor = .secondaryLabelColor
        asrStatusLabel.stringValue = "API Key cleared. Click Save to remove from Keychain."
        window?.makeFirstResponder(activeASRKeyField)
    }

    @objc private func handleSaveASR() {
        let engine: ASREngine = (asrEnginePopup.indexOfSelectedItem == 1) ? .whisperAPI : .appleSpeech
        let keyValue = currentASRKeyValue.trimmingCharacters(in: .whitespacesAndNewlines)

        if engine == .whisperAPI && keyValue.isEmpty {
            asrStatusLabel.textColor = .systemOrange
            asrStatusLabel.stringValue = "Enter an ASR API Key to enable Multilingual ASR."
            window?.makeFirstResponder(activeASRKeyField)
            return
        }

        do {
            try settings.saveASRConfiguration(
                engine: engine,
                baseURL: asrBaseURLField.stringValue,
                apiKey: keyValue,
                model: asrModelComboBox.stringValue
            )
            asrStatusLabel.textColor = .systemGreen
            asrStatusLabel.stringValue = engine == .whisperAPI
                ? "Saved. Multilingual ASR (\(settings.asrModel)) is now active."
                : "Saved. Apple Speech (Built-in) is active."
            onSettingsSaved?()
        } catch {
            asrStatusLabel.textColor = .systemRed
            asrStatusLabel.stringValue = error.localizedDescription
        }
    }

    // MARK: - Actions (LLM Refinement)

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
                self.enableSwitch.state = .on
            } catch {
                guard !Task.isCancelled, self.testGeneration == capturedGeneration else { return }
                self.statusLabel.textColor = .systemRed
                self.statusLabel.stringValue = error.localizedDescription
            }
        }
    }
}
