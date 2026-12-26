import AppKit
import SwiftUI

// MARK: - Root SwiftUI View

public struct AtelierSettingsRootView: View {
    @ObservedObject public var vm: SettingsViewModel
    @Environment(\.colorScheme) private var colorScheme

    public init(vm: SettingsViewModel) {
        self.vm = vm
    }

    private var canvasBackground: Color {
        colorScheme == .dark
            ? Color(red: 11/255, green: 27/255, blue: 24/255)
            : Color(red: 245/255, green: 240/255, blue: 228/255)
    }

    private var cardSurface: Color {
        colorScheme == .dark
            ? Color(red: 16/255, green: 42/255, blue: 37/255)
            : Color(red: 253/255, green: 250/255, blue: 244/255)
    }

    private var cardBorder: Color {
        colorScheme == .dark
            ? Color(red: 198/255, green: 154/255, blue: 75/255).opacity(0.28)
            : Color(red: 132/255, green: 96/255, blue: 30/255).opacity(0.20)
    }

    private var goldAccent: Color {
        colorScheme == .dark
            ? Color(red: 231/255, green: 201/255, blue: 131/255)
            : Color(red: 150/255, green: 108/255, blue: 32/255)
    }

    private let emerald = Color(red: 13/255, green: 53/255, blue: 46/255)
    private let goldBright = Color(red: 231/255, green: 201/255, blue: 131/255)
    private let ivory = Color(red: 248/255, green: 243/255, blue: 232/255)
    private let statusGreen = Color(red: 47/255, green: 168/255, blue: 102/255)

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(Color(red: 198/255, green: 154/255, blue: 75/255).opacity(0.45))
                .frame(width: 1)
            detailCanvas
        }
        .frame(width: 780, height: 576)
        .background(canvasBackground)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand Lockup (sits cleanly below macOS traffic lights)
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(red: 8/255, green: 36/255, blue: 31/255))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(goldBright.opacity(0.65), lineWidth: 1)
                        )
                    HStack(spacing: 2.5) {
                        ForEach([8.0, 14.0, 18.0, 13.0, 9.0], id: \.self) { h in
                            Capsule()
                                .fill(goldBright)
                                .frame(width: 2.5, height: h)
                        }
                    }
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 1) {
                    Text("VoiceInput")
                        .font(.system(size: 16, weight: .bold, design: .serif))
                        .foregroundColor(ivory)
                    Text("ATELIER")
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(2.0)
                        .foregroundColor(goldBright.opacity(0.85))
                }
            }
            .padding(.top, 40)
            .padding(.horizontal, 18)
            .padding(.bottom, 24)

            // Navigation items
            VStack(spacing: 4) {
                ForEach(SettingsViewModel.SidebarTab.allCases) { tab in
                    sidebarButton(for: tab)
                }
            }
            .padding(.horizontal, 12)

            Spacer()

            // Live status pill at bottom of sidebar
            VStack(alignment: .leading, spacing: 6) {
                Divider().background(goldBright.opacity(0.2))
                HStack(spacing: 6) {
                    Circle()
                        .fill((vm.axGranted && vm.micGranted) ? statusGreen : Color.orange)
                        .frame(width: 7, height: 7)
                    Text("Hold \(vm.hotkey.shortLabel) • \(vm.activeEngineBadgeText)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(ivory.opacity(0.85))
                        .lineLimit(1)
                }
                Text("Language: \(vm.language.shortLabel)")
                    .font(.system(size: 10))
                    .foregroundColor(ivory.opacity(0.55))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(width: 196)
        .background(emerald)
    }

    private func sidebarButton(for tab: SettingsViewModel.SidebarTab) -> some View {
        let isSelected = (vm.selectedTab == tab)
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                vm.selectedTab = tab
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isSelected ? emerald : goldBright.opacity(0.9))
                    .frame(width: 18)
                Text(tab.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? emerald : ivory.opacity(0.9))
                Spacer()
                if tab == .llm && vm.llmEnabled {
                    Circle().fill(statusGreen).frame(width: 6, height: 6)
                } else if tab == .general && (!vm.axGranted || !vm.micGranted) {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? goldBright : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Canvas

    @ViewBuilder
    private var detailCanvas: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch vm.selectedTab {
                case .speech:
                    speechModelsView
                case .llm:
                    llmRefinementView
                case .history:
                    historyView
                case .general:
                    generalSettingsView
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Tab 1: Speech Models (Top 3 Benchmark Deck)

    private var speechModelsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Speech Models")
                    .font(.system(size: 22, weight: .bold, design: .serif))
                Text("Top 3 benchmark multilingual ASR models for Chinese, English, Japanese, Korean & French.")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }

            // Quick Language Chips
            VStack(alignment: .leading, spacing: 8) {
                Text("RECOGNITION LANGUAGE")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundColor(goldAccent)

                HStack(spacing: 6) {
                    ForEach(RecognitionLanguage.allCases, id: \.rawValue) { lang in
                        let selected = (vm.language == lang)
                        Button {
                            vm.selectLanguage(lang)
                        } label: {
                            Text(lang == .auto ? "Auto-Detect" : lang.shortLabel)
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(selected ? emerald : cardSurface)
                                )
                                .foregroundColor(selected ? goldBright : .primary)
                                .overlay(
                                    Capsule()
                                        .stroke(selected ? goldBright.opacity(0.6) : cardBorder, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if vm.activeEngine == .localWhisper && vm.language == .auto {
                    Text("Tip: For short mixed Chinese + English sentences, Qwen3-ASR (#1) or locking 中文 avoids Whisper misclassifying short Chinese clips as English.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            // Strictly 3 Benchmark Model Cards
            VStack(spacing: 11) {
                qwen3Card
                localWhisperCard
                fastCloudCard
            }

            // Status Banner
            if !vm.asrStatusMessage.isEmpty {
                statusBanner(
                    text: vm.asrStatusMessage,
                    isLoading: vm.isTestingASR || vm.isInstallingRuntime,
                    isSuccess: vm.asrStatusIsSuccess,
                    isError: vm.asrStatusIsError
                )
            }

            // Quiet System Fallback Row
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Speech (Built-in Fallback)")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("Zero setup, instant single-language streaming.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                if vm.activeEngine == .appleSpeech {
                    Text("Active ✓")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(statusGreen)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(statusGreen.opacity(0.14)))
                } else {
                    Button("Use Built-in") {
                        vm.switchToAppleSpeech()
                    }
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(cardSurface))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(cardBorder, lineWidth: 1))
        }
    }

    // Card #1: Qwen3-ASR
    private var qwen3Card: some View {
        let isExpanded = (vm.expandedCard == .qwen3)
        let isActive = vm.isCardActive(.qwen3)
        return VStack(alignment: .leading, spacing: 12) {
            cardHeader(
                rank: "#1 BENCHMARK",
                title: "Qwen3-ASR (千问 ASR)",
                subtitle: "Best ZH / EN / JA / KO mixed code-switching • Never flips Chinese to English",
                tags: ["~0.35s", "Alibaba DashScope"],
                isActive: isActive,
                isExpanded: isExpanded
            ) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    vm.expandedCard = .qwen3
                }
            }

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Model")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 58, alignment: .leading)
                        ForEach(["qwen3-asr-flash", "paraformer-v2"], id: \.self) { m in
                            chipButton(title: m, selected: vm.qwenModel == m) {
                                vm.qwenModel = m
                            }
                        }
                    }

                    secretKeyRow(
                        label: "API Key",
                        placeholder: "Paste Alibaba DashScope API Key (sk-…)",
                        text: $vm.qwenAPIKey,
                        revealed: $vm.showQwenKey
                    )

                    HStack {
                        Spacer()
                        Button("Test Connection") { vm.testQwenASR() }
                            .disabled(vm.isTestingASR)
                        Button(isActive ? "Save Changes" : "Save & Activate") {
                            vm.saveAndActivateQwenASR()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(emerald)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isActive ? goldAccent : cardBorder, lineWidth: isActive ? 1.5 : 1)
        )
    }

    // Card #2: Whisper Large v3 Turbo (Local Metal On-Device)
    private var localWhisperCard: some View {
        let isExpanded = (vm.expandedCard == .localWhisper)
        let isActive = vm.isCardActive(.localWhisper)
        return VStack(alignment: .leading, spacing: 12) {
            cardHeader(
                rank: "#2 OFFLINE METAL",
                title: "Whisper Large v3 Turbo (Local)",
                subtitle: "100% On-Device Apple Silicon Metal GPU • Free forever, no API key",
                tags: ["547 MB", "Flash-Attn"],
                isActive: isActive,
                isExpanded: isExpanded
            ) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    vm.expandedCard = .localWhisper
                }
            }

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    // Runtime row
                    HStack {
                        Image(systemName: vm.runtimeAvailable ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundColor(vm.runtimeAvailable ? statusGreen : .orange)
                        Text(vm.runtimeAvailable ? "whisper.cpp Metal Runtime Ready" : "whisper.cpp Runtime Not Installed")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        if !vm.runtimeAvailable {
                            Button(vm.isInstallingRuntime ? "Installing…" : "Install Runtime") {
                                vm.installLocalRuntime()
                            }
                            .controlSize(.small)
                            .disabled(vm.isInstallingRuntime)
                        }
                    }

                    // Download source segmented selector
                    HStack(spacing: 8) {
                        Text("Mirror")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 58, alignment: .leading)
                        Picker("", selection: Binding(
                            get: { vm.downloadSource },
                            set: { vm.selectDownloadSource($0) }
                        )) {
                            Text("魔搭 ModelScope").tag(ModelDownloadSource.modelScope)
                            Text("HF-Mirror").tag(ModelDownloadSource.hfMirror)
                            Text("Hugging Face").tag(ModelDownloadSource.huggingFace)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    // Download progress or action row
                    if vm.isDownloadingModel {
                        VStack(alignment: .leading, spacing: 5) {
                            ProgressView(value: vm.downloadProgress)
                                .tint(goldAccent)
                            HStack {
                                Text(vm.downloadStatusText)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("Cancel") { vm.downloadOrCancelLocalModel() }
                                    .controlSize(.small)
                            }
                        }
                    } else {
                        HStack {
                            if vm.isLocalModelInstalled {
                                Label("Downloaded (547 MB)", systemImage: "internaldrive.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button(role: .destructive) {
                                    vm.deleteLocalModel()
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .controlSize(.small)
                                Button(isActive ? "Active ✓" : "Activate On-Device") {
                                    vm.activateLocalWhisper()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(emerald)
                                .disabled(isActive)
                            } else {
                                Text("Downloads once to Application Support/VoiceInput/Models")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("Download (547 MB)") {
                                    vm.downloadOrCancelLocalModel()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(emerald)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isActive ? goldAccent : cardBorder, lineWidth: isActive ? 1.5 : 1)
        )
    }

    // Card #3: Ultra-Fast Cloud (SenseVoiceSmall / Groq Turbo)
    private var fastCloudCard: some View {
        let isExpanded = (vm.expandedCard == .fastCloud)
        let isActive = vm.isCardActive(.fastCloud)
        return VStack(alignment: .leading, spacing: 12) {
            cardHeader(
                rank: "#3 ULTRA-FAST",
                title: "SenseVoice Small / Groq Turbo",
                subtitle: "Lowest cloud latency (~0.25s) • SiliconFlow (China) or Groq / OpenAI (Global)",
                tags: ["~0.25s", "OpenAI-Compatible"],
                isActive: isActive,
                isExpanded: isExpanded
            ) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    vm.expandedCard = .fastCloud
                }
            }

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Text("Provider")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 58, alignment: .leading)
                        ForEach([ASRProviderPreset.siliconFlow, .groq, .openAI, .localWhisper, .custom], id: \.rawValue) { preset in
                            let label: String = {
                                switch preset {
                                case .siliconFlow: return "SiliconFlow"
                                case .groq: return "Groq"
                                case .openAI: return "OpenAI"
                                case .localWhisper: return "LAN Node"
                                default: return "Custom"
                                }
                            }()
                            chipButton(title: label, selected: vm.fastCloudPreset == preset) {
                                vm.selectFastCloudPreset(preset)
                            }
                        }
                    }

                    if vm.fastCloudPreset == .custom || vm.fastCloudPreset == .localWhisper {
                        HStack(spacing: 8) {
                            Text("Base URL")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .frame(width: 58, alignment: .leading)
                            TextField(vm.fastCloudPreset == .localWhisper ? "http://192.168.1.50:8080/v1" : "https://api.example.com/v1", text: $vm.fastCloudBaseURL)
                                .textFieldStyle(.roundedBorder)
                            if vm.fastCloudPreset == .localWhisper {
                                Button(vm.isScanningLAN ? "Scanning…" : "Scan LAN") {
                                    vm.scanLANNodes()
                                }
                                .controlSize(.small)
                                .disabled(vm.isScanningLAN)
                            }
                        }
                        if vm.fastCloudPreset == .localWhisper && !vm.discoveredLANNodes.isEmpty {
                            HStack(spacing: 6) {
                                Spacer().frame(width: 58)
                                ForEach(vm.discoveredLANNodes) { node in
                                    chipButton(title: "\(node.name) (\(node.host))", selected: vm.fastCloudBaseURL == node.baseURL) {
                                        vm.selectLANNode(node)
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Text("Model")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 58, alignment: .leading)
                        TextField("Model ID", text: $vm.fastCloudModel)
                            .textFieldStyle(.roundedBorder)
                    }

                    secretKeyRow(
                        label: "API Key",
                        placeholder: "Paste API Key",
                        text: $vm.fastCloudAPIKey,
                        revealed: $vm.showFastCloudKey
                    )

                    HStack {
                        Spacer()
                        Button("Test Connection") { vm.testFastCloudASR() }
                            .disabled(vm.isTestingASR)
                        Button(isActive ? "Save Changes" : "Save & Activate") {
                            vm.saveAndActivateFastCloudASR()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(emerald)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isActive ? goldAccent : cardBorder, lineWidth: isActive ? 1.5 : 1)
        )
    }

    // MARK: - Tab 2: LLM Refinement

    private var llmRefinementView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LLM Refinement")
                        .font(.system(size: 22, weight: .bold, design: .serif))
                    Text("Conservatively fixes homophones & tech terms (e.g. 配森 → Python) without rewriting.")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { vm.llmEnabled },
                    set: { vm.toggleLLMEnabled($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("PROVIDER PRESET")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundColor(goldAccent)

                HStack(spacing: 6) {
                    ForEach(LLMProviderPreset.allCases, id: \.rawValue) { preset in
                        let shortName: String = {
                            switch preset {
                            case .gemini: return "Gemini"
                            case .openAI: return "OpenAI"
                            case .deepSeek: return "DeepSeek"
                            case .ollama: return "Ollama"
                            case .custom: return "Custom"
                            }
                        }()
                        chipButton(title: shortName, selected: vm.llmPreset == preset) {
                            vm.selectLLMPreset(preset)
                        }
                    }
                }

                Divider()

                HStack(spacing: 8) {
                    Text("Base URL")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .frame(width: 68, alignment: .leading)
                    TextField(AppSettings.defaultBaseURL, text: $vm.llmBaseURL)
                        .textFieldStyle(.roundedBorder)
                }

                secretKeyRow(
                    label: "API Key",
                    placeholder: "Paste API Key (stored in macOS Keychain)",
                    text: $vm.llmAPIKey,
                    revealed: $vm.showLLMKey,
                    labelWidth: 68
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Model")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 68, alignment: .leading)
                        TextField(AppSettings.defaultModel, text: $vm.llmModel)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack(spacing: 6) {
                        Spacer().frame(width: 68)
                        ForEach(vm.llmPreset.suggestedModels, id: \.self) { suggested in
                            chipButton(title: suggested, selected: vm.llmModel == suggested) {
                                vm.llmModel = suggested
                            }
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button("Test Connection") { vm.testLLMConnection() }
                        .disabled(vm.isTestingLLM)
                    Button("Save") { vm.saveLLMSettings() }
                        .buttonStyle(.borderedProminent)
                        .tint(emerald)
                }
                .padding(.top, 4)

                Divider()

                Toggle(isOn: Binding(
                    get: { vm.sendVoiceProfileToLLM },
                    set: { vm.setSendVoiceProfileToLLM($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Send Local Vocabulary & Accent Context to LLM (隐私开关)")
                            .font(.system(size: 12, weight: .medium))
                        Text("Off by default. When enabled, custom vocabulary, locally learned terms, and accent hints are included in requests to your configured LLM endpoint.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))

            if !vm.llmStatusMessage.isEmpty {
                statusBanner(
                    text: vm.llmStatusMessage,
                    isLoading: vm.isTestingLLM,
                    isSuccess: vm.llmStatusIsSuccess,
                    isError: vm.llmStatusIsError
                )
            }
        }
    }

    // MARK: - Tab 3: Transcript Inbox & Clipboard History (青竹传音箱)

    private var historyView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("青竹传音箱 · Inbox & Clipboard")
                        .font(.system(size: 22, weight: .bold, design: .serif))
                    Text("Compare Raw vs. Refined transcripts or restore any previous clipboard entry in 1 click.")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                if vm.inboxSegment == 0 && !vm.historyRecords.isEmpty {
                    Button("Clear Transcripts", role: .destructive) { vm.clearHistory() }
                        .controlSize(.small)
                } else if vm.inboxSegment == 1 && !vm.clipboardRecords.isEmpty {
                    Button("Clear Clipboard", role: .destructive) { vm.clearClipboardHistory() }
                        .controlSize(.small)
                }
            }

            Picker("", selection: $vm.inboxSegment) {
                Text("Transcripts (\(vm.historyRecords.count))").tag(0)
                Text("Clipboard History (\(vm.clipboardRecords.count))").tag(1)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField(vm.inboxSegment == 0 ? "Search transcripts…" : "Search clipboard history…", text: $vm.historySearch)
                    .textFieldStyle(.plain)
                if !vm.historySearch.isEmpty {
                    Button { vm.historySearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(cardSurface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(cardBorder, lineWidth: 1))

            if vm.inboxSegment == 0 {
                if vm.filteredHistory.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 28))
                            .foregroundColor(goldAccent.opacity(0.7))
                        Text(vm.historyRecords.isEmpty ? "No dictations recorded yet" : "No matching transcripts")
                            .font(.system(size: 13.5, weight: .medium))
                        Text("Hold \(vm.hotkey.shortLabel) anywhere on macOS to dictate (or double-tap for hands-free).")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                    .background(RoundedRectangle(cornerRadius: 12).fill(cardSurface))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(cardBorder, lineWidth: 1))
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.filteredHistory) { record in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(record.text)
                                        .font(.system(size: 13))
                                        .textSelection(.enabled)
                                    if record.hasDistinctRawText, let raw = record.rawText {
                                        Text("Raw: \(raw)")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                    HStack(spacing: 8) {
                                        Text(record.timestamp, style: .time)
                                        if let app = record.sourceAppName, !app.isEmpty {
                                            Text("•")
                                            Text(app).foregroundColor(.primary.opacity(0.75))
                                        }
                                        Text("•")
                                        Text(record.engineLabel)
                                        Text("•")
                                        Text(record.languageLabel)
                                        Text("•")
                                        Text("\(record.latencyMs) ms")
                                            .foregroundColor(goldAccent)
                                    }
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                                }
                                Spacer()
                                HStack(spacing: 4) {
                                    if record.hasDistinctRawText {
                                        Button("Raw") { vm.copyRawHistoryRecord(record) }
                                            .controlSize(.small)
                                            .help("Copy original unrefined ASR text")
                                    }
                                    Button {
                                        vm.copyHistoryRecord(record)
                                    } label: {
                                        Image(systemName: vm.copiedRecordID == record.id ? "checkmark" : "doc.on.doc")
                                            .foregroundColor(vm.copiedRecordID == record.id ? statusGreen : .primary)
                                    }
                                    .controlSize(.small)
                                    .help("Copy final text to clipboard")

                                    Button {
                                        vm.deleteHistoryRecord(record.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .controlSize(.small)
                                    .help("Delete entry")
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 10).fill(cardSurface))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(cardBorder, lineWidth: 1))
                        }
                    }
                }
            } else {
                if vm.filteredClipboardHistory.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 28))
                            .foregroundColor(goldAccent.opacity(0.7))
                        Text("No clipboard history yet")
                            .font(.system(size: 13.5, weight: .medium))
                        Text("Your previous clipboard items are safely archived here before every dictation paste.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                    .background(RoundedRectangle(cornerRadius: 12).fill(cardSurface))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(cardBorder, lineWidth: 1))
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.filteredClipboardHistory) { item in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.text)
                                        .font(.system(size: 12.5))
                                        .lineLimit(3)
                                        .textSelection(.enabled)
                                    HStack(spacing: 8) {
                                        Text(item.timestamp, style: .time)
                                        Text("•")
                                        Text(item.sourceLabel).foregroundColor(goldAccent)
                                    }
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                                }
                                Spacer()
                                HStack(spacing: 4) {
                                    Button {
                                        vm.copyClipboardRecord(item)
                                    } label: {
                                        Image(systemName: vm.copiedClipboardID == item.id ? "checkmark" : "arrow.uturn.left.circle")
                                            .foregroundColor(vm.copiedClipboardID == item.id ? statusGreen : .primary)
                                    }
                                    .controlSize(.small)
                                    .help("Restore to system clipboard")

                                    Button {
                                        vm.deleteClipboardRecord(item.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .controlSize(.small)
                                    .help("Delete entry")
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 10).fill(cardSurface))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(cardBorder, lineWidth: 1))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: General & Permissions

    private var generalSettingsView: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("General & Permissions")
                    .font(.system(size: 22, weight: .bold, design: .serif))
                Text("Customize your Push-to-Talk key and check macOS privacy permissions.")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }

            // Visual Keycap Picker
            VStack(alignment: .leading, spacing: 10) {
                Text("PUSH-TO-TALK HOTKEY")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundColor(goldAccent)

                HStack(spacing: 8) {
                    ForEach(PushToTalkKey.allCases, id: \.rawValue) { key in
                        let selected = (vm.hotkey == key)
                        Button {
                            vm.selectHotkey(key)
                        } label: {
                            VStack(spacing: 4) {
                                Text(key.shortLabel)
                                    .font(.system(size: 14, weight: .bold))
                                Text(key == .fn ? "Globe" : "Hold")
                                    .font(.system(size: 10))
                                    .opacity(0.75)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? emerald : cardSurface)
                            )
                            .foregroundColor(selected ? goldBright : .primary)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(selected ? goldBright : cardBorder, lineWidth: selected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("Tip: Hold for Push-to-Talk, or double-tap quickly to lock hands-free continuous dictation (tap again to finish).")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))

            // Custom Vocabulary & Sound Feedback
            VStack(alignment: .leading, spacing: 12) {
                Text("PERSONAL VOCABULARY & FEEDBACK")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundColor(goldAccent)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Custom Vocabulary (comma-separated names, brands, or tech terms)")
                        .font(.system(size: 12, weight: .medium))
                    TextField("e.g. VoiceInput, Cloudflare, Qwen3-ASR, DeepSeek, ModelScope", text: Binding(
                        get: { vm.customVocabulary },
                        set: { vm.saveCustomVocabulary($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    Text("Automatically boosts recognition accuracy across Apple Speech, Local Whisper, and LLM Refinement.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                Divider()

                Toggle(isOn: Binding(
                    get: { vm.autoPressEnter },
                    set: { vm.setAutoPressEnter($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Press Enter after Insert (松手自动回车)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Automatically presses Return after pasting into an external input field (never inside VoiceInput).")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                Toggle(isOn: Binding(
                    get: { vm.smartAppProfilesEnabled },
                    set: { vm.setSmartAppProfiles($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Smart Per-App Profiles (按应用智能策略)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Automatically suppresses Auto-Enter in Terminals, IDEs (VS Code / Cursor / Xcode), and Docs/Mail while keeping instant send in Chat apps.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                Toggle(isOn: Binding(
                    get: { vm.voiceIsolationEnabled },
                    set: { vm.setVoiceIsolation($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hardware Voice Isolation (系统级神经降噪 VoiceProcessingIO)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Uses macOS CoreAudio neural noise suppression & echo cancellation to filter keyboard clicks and cafe chatter.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                Toggle(isOn: Binding(
                    get: { vm.provisionalPreviewEnabled },
                    set: { vm.setProvisionalPreview($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dual-Stage Live Preview (双阶段实时预览 → 最终精修)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Streams live provisional words in the capsule while recording with Local Whisper / Cloud / LAN ASR, then commits the high-accuracy final text.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                Toggle(isOn: Binding(
                    get: { vm.soundFeedbackEnabled },
                    set: { vm.setSoundFeedback($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Subtle Completion Sound")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Plays a quiet confirmation tick after text is inserted.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))

            // Local Adaptive Voice Profile (100% On-Device)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("LOCAL VOICE PROFILE (100% ON-DEVICE)")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.2)
                        .foregroundColor(goldAccent)
                    Spacer()
                    if vm.learnedDictationCount > 0 || vm.voiceprintSamplesCount > 0 || vm.accentProfile != .standard {
                        Button("Reset Profile") { vm.resetLocalVoiceProfile() }
                            .controlSize(.small)
                    }
                }

                HStack(spacing: 8) {
                    Text("Accent / Dialect")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 104, alignment: .leading)
                    Picker("", selection: Binding(
                        get: { vm.accentProfile },
                        set: { vm.selectAccentProfile($0) }
                    )) {
                        ForEach(AccentProfile.allCases, id: \.rawValue) { profile in
                            Text(profile.displayName).tag(profile)
                        }
                    }
                    .labelsHidden()
                }

                Text(vm.learnedTerms.isEmpty
                     ? "Auto-learned terms: speaks \(vm.learnedDictationCount) times — recurring tech terms & names are learned locally."
                     : "Auto-learned locally (\(vm.learnedDictationCount) dictations): " + vm.learnedTerms.joined(separator: ", "))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                Divider()

                Toggle(isOn: Binding(
                    get: { vm.voiceprintFilterEnabled },
                    set: { vm.setVoiceprintFilterEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Speaker Voiceprint Filter (本机声纹识别与旁人语音过滤)")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(vm.voiceprintSamplesCount >= 3
                                 ? "已激活 · \(vm.voiceprintSamplesCount) 次学习"
                                 : "校准中 \(vm.voiceprintSamplesCount)/3")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(vm.voiceprintSamplesCount >= 3 ? statusGreen : goldAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill((vm.voiceprintSamplesCount >= 3 ? statusGreen : goldAccent).opacity(0.14)))
                        }
                        Text("Continuously learns your voiceprint locally via Apple Accelerate and drops interrupting background speakers before transcription.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                VStack(alignment: .leading, spacing: 3) {
                    Text("RESOURCE FOOTPRINT & REQUIREMENTS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.2)
                        .foregroundColor(goldAccent)
                    Text("• Idle: ~35 MB RAM, 0% CPU (Local Whisper auto-sleeps after 5 min idle to reclaim ~700 MB).")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text("• Min Spec: macOS 14+ / 2-core CPU / 50 MB disk (Cloud/Apple) or Apple Silicon / 8 GB RAM / 600 MB disk (Local Whisper).")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))

            // Permissions Health Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("MACOS PRIVACY PERMISSIONS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.2)
                        .foregroundColor(goldAccent)
                    Spacer()
                    Button("Refresh") { vm.refreshPermissions() }
                        .controlSize(.small)
                }

                permissionRow(
                    title: "Accessibility",
                    subtitle: "Required for global Push-to-Talk hotkey & Cmd+V paste.",
                    granted: vm.axGranted,
                    anchor: "Privacy_Accessibility",
                    promptAX: true
                )
                Divider()
                permissionRow(
                    title: "Microphone",
                    subtitle: "Required to capture your voice while holding the hotkey.",
                    granted: vm.micGranted,
                    anchor: "Privacy_Microphone",
                    promptAX: false
                )
                Divider()
                permissionRow(
                    title: "Speech Recognition",
                    subtitle: "Only needed for Apple Speech (optional for Qwen3-ASR & Local Whisper).",
                    granted: vm.speechGranted,
                    anchor: "Privacy_SpeechRecognition",
                    promptAX: false
                )
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))
        }
    }

    // MARK: - Reusable Atelier Components

    private func cardHeader(
        rank: String,
        title: String,
        subtitle: String,
        tags: [String],
        isActive: Bool,
        isExpanded: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(rank)
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(0.8)
                            .foregroundColor(emerald)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(goldBright))

                        ForEach(tags, id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.12)))
                        }
                    }

                    Text(title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(.primary)

                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    if isActive {
                        Text("Active ✓")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(statusGreen)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(statusGreen.opacity(0.15)))
                    }
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func secretKeyRow(
        label: String,
        placeholder: String,
        text: Binding<String>,
        revealed: Binding<Bool>,
        labelWidth: CGFloat = 58
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .frame(width: labelWidth, alignment: .leading)

            Group {
                if revealed.wrappedValue {
                    TextField(placeholder, text: text)
                } else {
                    SecureField(placeholder, text: text)
                }
            }
            .textFieldStyle(.roundedBorder)

            Button {
                revealed.wrappedValue.toggle()
            } label: {
                Image(systemName: revealed.wrappedValue ? "eye.slash" : "eye")
            }
            .controlSize(.small)
            .help("Show or hide API Key")

            Button {
                text.wrappedValue = ""
            } label: {
                Image(systemName: "xmark.circle")
            }
            .controlSize(.small)
            .help("Clear API Key")
        }
    }

    private func chipButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? emerald : Color.secondary.opacity(0.10))
                )
                .foregroundColor(selected ? goldBright : .primary)
        }
        .buttonStyle(.plain)
    }

    private func permissionRow(
        title: String,
        subtitle: String,
        granted: Bool,
        anchor: String,
        promptAX: Bool
    ) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 15))
                .foregroundColor(granted ? statusGreen : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            if granted {
                Text("Granted")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(statusGreen)
            } else {
                Button("Open Settings") {
                    vm.onOpenPrivacy?(anchor, promptAX)
                }
                .controlSize(.small)
            }
        }
    }

    private func statusBanner(text: String, isLoading: Bool, isSuccess: Bool, isError: Bool) -> some View {
        HStack(spacing: 8) {
            if isLoading {
                ProgressView().controlSize(.small)
            } else if isSuccess {
                Image(systemName: "checkmark.circle.fill").foregroundColor(statusGreen)
            } else if isError {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.red)
            }
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(isError ? .red : (isSuccess ? statusGreen : .secondary))
                .textSelection(.enabled)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isError ? Color.red.opacity(0.08) : (isSuccess ? statusGreen.opacity(0.10) : cardSurface))
        )
    }
}
