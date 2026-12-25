import AppKit
import Foundation

@MainActor
public final class LLMSettingsWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    public var onSettingsSaved: (() -> Void)?

    private let settings: AppSettings
    private let refiner: LLMRefining

    private let baseURLField = NSTextField()
    private let apiKeyField = NSSecureTextField()
    private let modelField = NSTextField()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let testButton = NSButton()
    private let saveButton = NSButton()

    private var activeTestTask: Task<Void, Never>?
    private var testGeneration: UInt64 = 0

    public init(settings: AppSettings = .shared, refiner: LLMRefining = LLMRefiner()) {
        self.settings = settings
        self.refiner = refiner

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 472, height: 304),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "LLM Refinement Settings"
        window.isReleasedWhenClosed = false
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
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        cancelInFlightTest()
    }

    public func controlTextDidChange(_ obj: Notification) {
        // Invalidate any stale in-flight Test result if the user edits a field
        if activeTestTask != nil {
            cancelInFlightTest()
            statusLabel.stringValue = ""
        }
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown

        let headerTitle = NSTextField(labelWithString: "LLM Refinement")
        headerTitle.font = NSFont.systemFont(ofSize: 15, weight: .semibold)

        let headerSubtitle = NSTextField(labelWithString: "Conservative ASR correction via OpenAI-compatible API (HTTPS or localhost).")
        headerSubtitle.font = NSFont.systemFont(ofSize: 11.5)
        headerSubtitle.textColor = .secondaryLabelColor

        let divider = NSBox()
        divider.boxType = .separator

        let baseURLLabel = makeLabel("API Base URL:")
        let apiKeyLabel = makeLabel("API Key:")
        let modelLabel = makeLabel("Model:")

        baseURLField.placeholderString = AppSettings.defaultBaseURL
        baseURLField.usesSingleLineMode = true
        baseURLField.lineBreakMode = .byTruncatingTail
        baseURLField.delegate = self

        apiKeyField.placeholderString = "sk-... (leave empty to clear)"
        apiKeyField.usesSingleLineMode = true
        apiKeyField.delegate = self

        modelField.placeholderString = AppSettings.defaultModel
        modelField.usesSingleLineMode = true
        modelField.delegate = self

        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byWordWrapping

        testButton.title = "Test"
        testButton.bezelStyle = .rounded
        testButton.target = self
        testButton.action = #selector(handleTest)

        saveButton.title = "Save"
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(handleSave)

        let views: [NSView] = [
            iconView, headerTitle, headerSubtitle, divider,
            baseURLLabel, baseURLField,
            apiKeyLabel, apiKeyField,
            modelLabel, modelField,
            statusLabel, testButton, saveButton
        ]
        views.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36),

            headerTitle.topAnchor.constraint(equalTo: iconView.topAnchor, constant: 1),
            headerTitle.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            headerTitle.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            headerSubtitle.topAnchor.constraint(equalTo: headerTitle.bottomAnchor, constant: 2),
            headerSubtitle.leadingAnchor.constraint(equalTo: headerTitle.leadingAnchor),
            headerSubtitle.trailingAnchor.constraint(equalTo: headerTitle.trailingAnchor),

            divider.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 14),
            divider.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            divider.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            baseURLLabel.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 18),
            baseURLLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            baseURLLabel.widthAnchor.constraint(equalToConstant: 96),

            baseURLField.centerYAnchor.constraint(equalTo: baseURLLabel.centerYAnchor),
            baseURLField.leadingAnchor.constraint(equalTo: baseURLLabel.trailingAnchor, constant: 10),
            baseURLField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            apiKeyLabel.topAnchor.constraint(equalTo: baseURLLabel.bottomAnchor, constant: 22),
            apiKeyLabel.leadingAnchor.constraint(equalTo: baseURLLabel.leadingAnchor),
            apiKeyLabel.widthAnchor.constraint(equalTo: baseURLLabel.widthAnchor),

            apiKeyField.centerYAnchor.constraint(equalTo: apiKeyLabel.centerYAnchor),
            apiKeyField.leadingAnchor.constraint(equalTo: baseURLField.leadingAnchor),
            apiKeyField.trailingAnchor.constraint(equalTo: baseURLField.trailingAnchor),

            modelLabel.topAnchor.constraint(equalTo: apiKeyLabel.bottomAnchor, constant: 22),
            modelLabel.leadingAnchor.constraint(equalTo: baseURLLabel.leadingAnchor),
            modelLabel.widthAnchor.constraint(equalTo: baseURLLabel.widthAnchor),

            modelField.centerYAnchor.constraint(equalTo: modelLabel.centerYAnchor),
            modelField.leadingAnchor.constraint(equalTo: baseURLField.leadingAnchor),
            modelField.trailingAnchor.constraint(equalTo: baseURLField.trailingAnchor),

            statusLabel.topAnchor.constraint(equalTo: modelField.bottomAnchor, constant: 16),
            statusLabel.leadingAnchor.constraint(equalTo: baseURLLabel.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: baseURLField.trailingAnchor),

            saveButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
            saveButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            saveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 76),

            testButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            testButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -10),
            testButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 76)
        ])
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.alignment = .right
        label.font = NSFont.systemFont(ofSize: 13)
        return label
    }

    private func loadCurrentValues() {
        baseURLField.stringValue = settings.llmBaseURL
        apiKeyField.stringValue = settings.llmAPIKey
        modelField.stringValue = settings.llmModel
    }

    private func cancelInFlightTest() {
        testGeneration &+= 1
        activeTestTask?.cancel()
        activeTestTask = nil
        testButton.isEnabled = true
    }

    @objc private func handleSave() {
        cancelInFlightTest()

        do {
            try settings.saveLLMConfiguration(
                baseURL: baseURLField.stringValue,
                apiKey: apiKeyField.stringValue,
                model: modelField.stringValue
            )
        } catch {
            statusLabel.textColor = .systemRed
            statusLabel.stringValue = "Save failed: \(error.localizedDescription)"
            return
        }

        statusLabel.textColor = .systemGreen
        if settings.llmAPIKey.isEmpty {
            statusLabel.stringValue = "Saved (API Key cleared)."
        } else {
            statusLabel.stringValue = "Settings saved."
        }
        onSettingsSaved?()
    }

    @objc private func handleTest() {
        guard activeTestTask == nil else { return }

        let config = LLMConfiguration(
            baseURL: baseURLField.stringValue,
            apiKey: apiKeyField.stringValue,
            model: modelField.stringValue
        )

        testGeneration &+= 1
        let capturedGeneration = testGeneration
        testButton.isEnabled = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "Testing connection..."

        activeTestTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer {
                if self.testGeneration == capturedGeneration {
                    self.activeTestTask = nil
                    self.testButton.isEnabled = true
                }
            }

            do {
                let result = try await self.refiner.testConnection(configuration: config)
                guard !Task.isCancelled, self.testGeneration == capturedGeneration else { return }
                self.statusLabel.textColor = .systemGreen
                self.statusLabel.stringValue = "Success! Response: \(result)"
            } catch {
                guard !Task.isCancelled, self.testGeneration == capturedGeneration else { return }
                self.statusLabel.textColor = .systemRed
                self.statusLabel.stringValue = "Failed: \(error.localizedDescription)"
            }
        }
    }
}
