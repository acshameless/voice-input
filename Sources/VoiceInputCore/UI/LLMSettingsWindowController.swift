import AppKit
import Foundation

@MainActor
public final class LLMSettingsWindowController: NSWindowController {
    public var onSettingsSaved: (() -> Void)?

    private let settings: AppSettings
    private let refiner: LLMRefiner

    private let baseURLField = NSTextField()
    private let apiKeyField = NSSecureTextField()
    private let modelField = NSTextField()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let testButton = NSButton()
    private let saveButton = NSButton()

    private var isTesting = false

    public init(settings: AppSettings = .shared, refiner: LLMRefiner = LLMRefiner()) {
        self.settings = settings
        self.refiner = refiner

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 248),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "LLM Refinement Settings"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        setupUI()
        loadCurrentValues()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func showWindowAndFocus() {
        loadCurrentValues()
        statusLabel.stringValue = ""
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let baseURLLabel = makeLabel("API Base URL:")
        let apiKeyLabel = makeLabel("API Key:")
        let modelLabel = makeLabel("Model:")

        baseURLField.placeholderString = AppSettings.defaultBaseURL
        baseURLField.usesSingleLineMode = true
        baseURLField.lineBreakMode = .byTruncatingTail

        apiKeyField.placeholderString = "sk-... (leave empty to clear)"
        apiKeyField.usesSingleLineMode = true

        modelField.placeholderString = AppSettings.defaultModel
        modelField.usesSingleLineMode = true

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
            baseURLLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24),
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

    @objc private func handleSave() {
        settings.llmBaseURL = baseURLField.stringValue
        // Explicitly allow clearing API Key to empty string
        settings.llmAPIKey = apiKeyField.stringValue
        settings.llmModel = modelField.stringValue

        statusLabel.textColor = .systemGreen
        if settings.llmAPIKey.isEmpty {
            statusLabel.stringValue = "Saved (API Key cleared)."
        } else {
            statusLabel.stringValue = "Settings saved."
        }
        onSettingsSaved?()
    }

    @objc private func handleTest() {
        guard !isTesting else { return }

        let baseURL = baseURLField.stringValue
        let apiKey = apiKeyField.stringValue
        let model = modelField.stringValue

        isTesting = true
        testButton.isEnabled = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "Testing connection..."

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer {
                self.isTesting = false
                self.testButton.isEnabled = true
            }

            do {
                let result = try await self.refiner.testConnection(
                    baseURL: baseURL,
                    apiKey: apiKey,
                    model: model
                )
                self.statusLabel.textColor = .systemGreen
                self.statusLabel.stringValue = "Success! Response: \(result)"
            } catch {
                self.statusLabel.textColor = .systemRed
                self.statusLabel.stringValue = "Failed: \(error.localizedDescription)"
            }
        }
    }
}
