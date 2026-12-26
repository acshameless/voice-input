import AppKit
import Foundation
import SwiftUI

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

/// Custom NSWindow subclass that ensures reliable Cmd+A/C/V/X/Z/W & Escape handling in LSUIElement apps.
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

/// Native SwiftUI-backed Atelier Settings window hosted in an `NSHostingController`.
@MainActor
public final class LLMSettingsWindowController: NSWindowController {
    public enum Pane: Int {
        case speech = 0
        case llm = 1
        case history = 2
        case general = 3
    }

    public var onSettingsSaved: (() -> Void)? {
        didSet { viewModel.onSettingsChanged = onSettingsSaved }
    }
    public var onSelectHotkey: ((PushToTalkKey) -> Void)? {
        didSet { viewModel.onSelectHotkey = onSelectHotkey }
    }
    public var onOpenPrivacy: ((String, Bool) -> Void)? {
        didSet { viewModel.onOpenPrivacy = onOpenPrivacy }
    }

    private let viewModel: SettingsViewModel

    public init(
        settings: AppSettings = .shared,
        refiner: LLMRefining = LLMRefiner(),
        modelManager: LocalASRModelManager = .shared
    ) {
        let vm = SettingsViewModel(settings: settings, refiner: refiner, modelManager: modelManager)
        self.viewModel = vm

        let hostingController = NSHostingController(rootView: AtelierSettingsRootView(vm: vm))

        let window = EditableSettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 616),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "VoiceInput Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.contentViewController = hostingController
        window.center()

        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func showWindowAndFocus(pane: Pane = .speech) {
        viewModel.reloadFromSettings()
        viewModel.refreshPermissions()
        switch pane {
        case .speech: viewModel.selectedTab = .speech
        case .llm: viewModel.selectedTab = .llm
        case .history: viewModel.selectedTab = .history
        case .general: viewModel.selectedTab = .general
        }
        window?.center()

        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    public func syncEnabledState() {
        viewModel.syncExternalChanges()
    }
}
