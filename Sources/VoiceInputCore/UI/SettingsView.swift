import AppKit
import SwiftUI

// MARK: - Root SwiftUI Atelier Settings View (Vienna Secession Emerald & Gold Design System)

public struct AtelierSettingsRootView: View {
    @ObservedObject public var vm: SettingsViewModel
    @Environment(\.colorScheme) private var colorScheme

    public init(vm: SettingsViewModel) {
        self.vm = vm
    }

    // Palette harmonized directly with https://voice.shameless.top
    private var canvasBackground: Color {
        colorScheme == .dark
            ? Color(red: 9/255, green: 30/255, blue: 26/255)
            : Color(red: 245/255, green: 240/255, blue: 228/255)
    }

    private var cardSurface: Color {
        colorScheme == .dark
            ? Color(red: 14/255, green: 42/255, blue: 36/255)
            : Color(red: 252/255, green: 249/255, blue: 242/255)
    }

    private var surfaceTint: Color {
        colorScheme == .dark
            ? Color(red: 19/255, green: 52/255, blue: 45/255)
            : Color(red: 235/255, green: 227/255, blue: 209/255)
    }

    private var cardBorder: Color {
        colorScheme == .dark
            ? Color(red: 198/255, green: 154/255, blue: 75/255).opacity(0.28)
            : Color(red: 132/255, green: 96/255, blue: 30/255).opacity(0.22)
    }

    private var goldAccent: Color {
        colorScheme == .dark
            ? Color(red: 223/255, green: 186/255, blue: 114/255)
            : Color(red: 132/255, green: 96/255, blue: 30/255)
    }

    private let emerald = Color(red: 13/255, green: 53/255, blue: 46/255)
    private let emeraldDeep = Color(red: 8/255, green: 36/255, blue: 31/255)
    private let gold = Color(red: 198/255, green: 154/255, blue: 75/255)
    private let goldBright = Color(red: 223/255, green: 186/255, blue: 114/255)
    private let ivory = Color(red: 248/255, green: 243/255, blue: 232/255)
    private let statusGreen = Color(red: 47/255, green: 168/255, blue: 102/255)

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(gold.opacity(0.45))
                .frame(width: 1)
            detailCanvas
        }
        .frame(width: 820, height: 616)
        .background(canvasBackground)
    }

    // MARK: - Sidebar (Venetian Emerald)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand Lockup below macOS traffic lights
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(emeraldDeep)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(goldBright.opacity(0.70), lineWidth: 1)
                        )
                    HStack(spacing: 2.5) {
                        ForEach([7.0, 13.0, 18.0, 12.0, 8.0], id: \.self) { h in
                            Capsule()
                                .fill(goldBright)
                                .frame(width: 2.4, height: h)
                        }
                    }
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 1) {
                    Text("VoiceInput")
                        .font(.system(size: 16.5, weight: .bold, design: .serif))
                        .foregroundColor(ivory)
                    Text(L10n.t("brand_sub", lang: vm.uiLanguage))
                        .font(.system(size: 10, weight: .medium))
                        .tracking(1.6)
                        .foregroundColor(goldBright.opacity(0.85))
                }
            }
            .padding(.top, 42)
            .padding(.horizontal, 18)
            .padding(.bottom, 26)

            // 4 Clear Top-Level Tabs
            VStack(spacing: 5) {
                ForEach(SettingsViewModel.SidebarTab.allCases) { tab in
                    sidebarButton(for: tab)
                }
            }
            .padding(.horizontal, 12)

            Spacer()

            // Active Runtime Summary Footer
            VStack(alignment: .leading, spacing: 7) {
                Rectangle()
                    .fill(gold.opacity(0.28))
                    .frame(height: 1)
                    .padding(.bottom, 4)

                HStack(spacing: 7) {
                    Circle()
                        .fill((vm.axGranted && vm.micGranted) ? statusGreen : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(vm.activeEngineBadgeText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(ivory)
                    Spacer()
                    Text(vm.hotkey.shortLabel)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(goldBright)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(emeraldDeep))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(gold.opacity(0.45), lineWidth: 0.75))
                }

                Text("Lang: \(vm.language.shortLabel)  ·  \(vm.llmEnabled ? "AI On" : "Direct")")
                    .font(.system(size: 10.5))
                    .foregroundColor(ivory.opacity(0.60))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
        }
        .frame(width: 204)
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
                    .foregroundColor(isSelected ? emeraldDeep : goldBright.opacity(0.9))
                    .frame(width: 18)
                let tabTitle: String = {
                    switch tab {
                    case .speech: return L10n.t("tab_engine", lang: vm.uiLanguage)
                    case .llm: return L10n.t("tab_ai", lang: vm.uiLanguage)
                    case .history: return L10n.t("tab_inbox", lang: vm.uiLanguage)
                    case .general: return L10n.t("tab_prefs", lang: vm.uiLanguage)
                    }
                }()
                Text(tabTitle)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? emeraldDeep : ivory.opacity(0.92))
                Spacer()
                if tab == .llm && vm.llmEnabled {
                    Circle().fill(statusGreen).frame(width: 6, height: 6)
                } else if tab == .general && (!vm.axGranted || !vm.micGranted) {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9.5)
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
            VStack(alignment: .leading, spacing: 20) {
                switch vm.selectedTab {
                case .speech:
                    voiceEngineView
                case .llm:
                    aiAndCommandsView
                case .history:
                    inboxView
                case .general:
                    preferencesView
                }
            }
            .padding(.horizontal, 30)
            .padding(.top, 28)
            .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Tab 1: Voice Engine (Clean 3-Category Architecture)

    private var voiceEngineView: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader(
                eyebrow: L10n.t("engine_eyebrow", lang: vm.uiLanguage),
                title: L10n.t("engine_title", lang: vm.uiLanguage),
                subtitle: L10n.t("engine_sub", lang: vm.uiLanguage)
            )

            // Recognition Language Strip
            VStack(alignment: .leading, spacing: 8) {
                eyebrowLabel(L10n.t("rec_lang_eyebrow", lang: vm.uiLanguage))
                HStack(spacing: 6) {
                    ForEach(RecognitionLanguage.allCases, id: \.rawValue) { lang in
                        let selected = (vm.language == lang)
                        Button {
                            vm.selectLanguage(lang)
                        } label: {
                            Text(lang == .auto ? "Auto-Detect" : lang.shortLabel)
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(selected ? emerald : cardSurface))
                                .foregroundColor(selected ? goldBright : .primary)
                                .overlay(Capsule().stroke(selected ? gold.opacity(0.75) : cardBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 3-Way Category Switcher (On-Device | Cloud API | LAN Node)
            HStack(spacing: 8) {
                ForEach(SettingsViewModel.EngineCategory.allCases) { category in
                    let isSelected = (vm.selectedEngineCategory == category)
                    let isCategoryActive: Bool = {
                        switch category {
                        case .onDevice: return vm.activeEngine == .localWhisper || vm.activeEngine == .appleSpeech
                        case .cloudAPI: return vm.isCloudAPIActive
                        case .lanNode: return vm.isLANNodeActive
                        }
                    }()
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            vm.selectedEngineCategory = category
                        }
                    } label: {
                        HStack {
                            let catTitle: String = {
                                switch category {
                                case .onDevice: return L10n.t("cat_ondevice", lang: vm.uiLanguage)
                                case .cloudAPI: return L10n.t("cat_cloud", lang: vm.uiLanguage)
                                case .lanNode: return L10n.t("cat_lan", lang: vm.uiLanguage)
                                }
                            }()
                            let catSub: String = {
                                switch category {
                                case .onDevice: return L10n.t("cat_ondevice_sub", lang: vm.uiLanguage)
                                case .cloudAPI: return L10n.t("cat_cloud_sub", lang: vm.uiLanguage)
                                case .lanNode: return L10n.t("cat_lan_sub", lang: vm.uiLanguage)
                                }
                            }()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(catTitle)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(isSelected ? goldBright : .primary)
                                Text(catSub)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(isSelected ? ivory.opacity(0.72) : .secondary)
                            }
                            Spacer()
                            if isCategoryActive {
                                Circle()
                                    .fill(statusGreen)
                                    .frame(width: 7, height: 7)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? emerald : cardSurface))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(isSelected ? goldBright : cardBorder, lineWidth: isSelected ? 1.25 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Category Content
            switch vm.selectedEngineCategory {
            case .onDevice:
                onDeviceEnginesView
            case .cloudAPI:
                cloudAPIEngineView
            case .lanNode:
                lanNodeEngineView
            }

            if !vm.asrStatusMessage.isEmpty {
                statusBanner(
                    text: vm.asrStatusMessage,
                    isLoading: vm.isTestingASR || vm.isInstallingRuntime,
                    isSuccess: vm.asrStatusIsSuccess,
                    isError: vm.asrStatusIsError
                )
            }
        }
    }

    private var onDeviceEnginesView: some View {
        VStack(spacing: 12) {
            // Option 1: Local Whisper Metal (3 Curated Models)
            atelierCard(highlighted: vm.isLocalWhisperActive) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("Local Whisper (Metal GPU)")
                                    .font(.system(size: 15, weight: .semibold, design: .serif))
                                tagPill("3 Offline Models")
                            }
                            Text("100% offline multilingual ASR (ZH/EN/JA/KO/FR). Auto-sleeps after 5 min idle to reclaim RAM.")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if vm.isLocalWhisperActive {
                            activeBadge
                        }
                    }

                    Divider()

                    HStack {
                        Image(systemName: vm.runtimeAvailable ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundColor(vm.runtimeAvailable ? statusGreen : .orange)
                        Text(vm.runtimeAvailable ? "whisper.cpp Metal runtime ready" : "whisper.cpp runtime required")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        if !vm.runtimeAvailable {
                            Button(vm.isInstallingRuntime ? "Installing…" : "Install via Homebrew") {
                                vm.installLocalRuntime()
                            }
                            .controlSize(.small)
                            .disabled(vm.isInstallingRuntime)
                        }
                    }

                    HStack(spacing: 10) {
                        Text("Mirror")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 56, alignment: .leading)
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

                    // 3 Curated On-Device Model Rows
                    VStack(spacing: 8) {
                        ForEach(vm.localModelCatalog) { model in
                            let installed = vm.isLocalModelInstalled(model)
                            let active = vm.isLocalModelActive(model)
                            let downloading = (vm.downloadingLocalModelID == model.id)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .center, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(model.displayName)
                                                .font(.system(size: 12.5, weight: .semibold))
                                            tagPill(model.sizeDescription)
                                        }
                                        Text(model.detailDescription)
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if downloading {
                                        Button("Cancel") { vm.downloadOrCancelLocalModel(model) }
                                            .controlSize(.small)
                                    } else if installed {
                                        Button(role: .destructive) { vm.deleteLocalModel(model) } label: {
                                            Image(systemName: "trash")
                                        }
                                        .controlSize(.small)
                                        primaryButton(active ? "Active ✓" : "Activate", disabled: active) {
                                            vm.activateLocalWhisper(model: model)
                                        }
                                    } else {
                                        Button("Download") { vm.downloadOrCancelLocalModel(model) }
                                            .controlSize(.small)
                                    }
                                }
                                if downloading {
                                    ProgressView(value: vm.downloadProgress).tint(goldAccent)
                                    Text(vm.downloadStatusText)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(surfaceTint.opacity(active ? 0.65 : 0.35)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(active ? gold.opacity(0.75) : cardBorder, lineWidth: active ? 1.2 : 0.8)
                            )
                        }
                    }
                }
            }

            // Option 2: Apple Speech Built-in
            atelierCard(highlighted: vm.activeEngine == .appleSpeech) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("Apple Speech (macOS Native)")
                                .font(.system(size: 15, weight: .semibold, design: .serif))
                            tagPill("Zero Setup")
                        }
                        Text("Instant single-language streaming directly from macOS Speech framework.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if vm.activeEngine == .appleSpeech {
                        activeBadge
                    } else {
                        Button("Use Apple Speech") { vm.switchToAppleSpeech() }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private var cloudAPIEngineView: some View {
        atelierCard(highlighted: vm.isCloudAPIActive) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Cloud Multilingual API")
                            .font(.system(size: 15, weight: .semibold, design: .serif))
                        Text("Highest mixed-language accuracy (~0.25s–0.35s). API key encrypted in macOS Keychain.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if vm.isCloudAPIActive { activeBadge }
                }

                Divider()

                // Provider Chips
                HStack(spacing: 6) {
                    Text("Provider")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .frame(width: 64, alignment: .leading)
                    ForEach([ASRProviderPreset.dashScope, .siliconFlow, .groq, .openAI, .custom], id: \.rawValue) { preset in
                        let label: String = {
                            switch preset {
                            case .dashScope: return "Qwen3-ASR"
                            case .siliconFlow: return "SenseVoice"
                            case .groq: return "Groq"
                            case .openAI: return "OpenAI"
                            default: return "Custom"
                            }
                        }()
                        chipButton(title: label, selected: vm.cloudPreset == preset) {
                            vm.selectCloudPreset(preset)
                        }
                    }
                }

                if vm.cloudPreset == .custom {
                    HStack(spacing: 8) {
                        Text("Base URL")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 64, alignment: .leading)
                        TextField("https://api.example.com/v1", text: $vm.cloudBaseURL)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Model")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 64, alignment: .leading)
                        TextField("qwen3-asr-flash", text: $vm.cloudModel)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack(spacing: 6) {
                        Spacer().frame(width: 64)
                        ForEach(vm.cloudPreset.suggestedModels, id: \.self) { m in
                            chipButton(title: m, selected: vm.cloudModel == m) {
                                vm.cloudModel = m
                            }
                        }
                    }
                }

                secretKeyRow(
                    label: "API Key",
                    placeholder: "Paste provider API Key (stored in Keychain)",
                    text: $vm.cloudAPIKey,
                    revealed: $vm.showCloudKey,
                    labelWidth: 64
                )

                HStack {
                    Spacer()
                    Button("Test Connection") { vm.testCloudASR() }
                        .disabled(vm.isTestingASR)
                    primaryButton(vm.isCloudAPIActive ? "Save Changes" : "Save & Activate") {
                        vm.saveAndActivateCloudASR()
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private var lanNodeEngineView: some View {
        atelierCard(highlighted: vm.isLANNodeActive) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(L10n.t("lan_title", lang: vm.uiLanguage))
                                .font(.system(size: 15, weight: .semibold, design: .serif))
                            tagPill("LAN · Bonjour")
                        }
                        Text(L10n.t("lan_sub", lang: vm.uiLanguage))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if vm.isLANNodeActive { activeBadge }
                }

                Divider()

                HStack(spacing: 8) {
                    Text("Node URL")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .frame(width: 64, alignment: .leading)
                    TextField("http://192.168.1.50:8080/v1", text: $vm.lanBaseURL)
                        .textFieldStyle(.roundedBorder)
                    Button(vm.isScanningLAN ? "Scanning…" : "Scan LAN") {
                        vm.scanLANNodes()
                    }
                    .controlSize(.small)
                    .disabled(vm.isScanningLAN)
                }

                if !vm.discoveredLANNodes.isEmpty {
                    HStack(spacing: 6) {
                        Spacer().frame(width: 64)
                        ForEach(vm.discoveredLANNodes) { node in
                            chipButton(title: "\(node.name) (\(node.host))", selected: vm.lanBaseURL == node.baseURL) {
                                vm.selectLANNode(node)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    Text("Model")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .frame(width: 64, alignment: .leading)
                    TextField("whisper-1", text: $vm.lanModel)
                        .textFieldStyle(.roundedBorder)
                }

                secretKeyRow(
                    label: "Token",
                    placeholder: "Optional LAN auth token (defaults to 'lan')",
                    text: $vm.lanAPIKey,
                    revealed: $vm.showLANKey,
                    labelWidth: 64
                )

                HStack {
                    Spacer()
                    Button("Test Node") { vm.testLANASR() }
                        .disabled(vm.isTestingASR)
                    primaryButton(vm.isLANNodeActive ? "Save Changes" : "Save & Activate LAN") {
                        vm.saveAndActivateLANASR()
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Tab 2: AI & Commands

    private var aiAndCommandsView: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader(
                eyebrow: L10n.t("ai_eyebrow", lang: vm.uiLanguage),
                title: L10n.t("ai_title", lang: vm.uiLanguage),
                subtitle: L10n.t("ai_sub", lang: vm.uiLanguage)
            )

            // Master Toggle Card
            atelierCard(highlighted: vm.llmEnabled) {
                Toggle(isOn: Binding(
                    get: { vm.llmEnabled },
                    set: { vm.toggleLLMEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Conservative AI Refinement (保守纠错)")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Fixes only obvious homophones & tech terms (e.g. 配森 → Python) — never rewrites your wording.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }

            // Provider Configuration Card
            atelierCard(highlighted: false) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Text("Provider")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 68, alignment: .leading)
                        ForEach(LLMProviderPreset.allCases, id: \.rawValue) { preset in
                            chipButton(title: preset.title.components(separatedBy: " ").first ?? preset.title, selected: vm.llmPreset == preset) {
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
                        primaryButton("Save") { vm.saveLLMSettings() }
                    }
                    .padding(.top, 2)

                    Divider()

                    Toggle(isOn: Binding(
                        get: { vm.sendVoiceProfileToLLM },
                        set: { vm.setSendVoiceProfileToLLM($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Send Local Vocabulary & Accent Context to LLM (隐私开关)")
                                .font(.system(size: 12, weight: .medium))
                            Text("Off by default. Only when enabled are your custom terms, learned vocabulary, and accent hints sent to your LLM endpoint.")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                }
            }

            // Voice Command Mode Guide Card
            atelierCard(highlighted: false) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 18))
                        .foregroundColor(goldAccent)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text("Voice Command Mode · 语音指令改写")
                                .font(.system(size: 13.5, weight: .semibold))
                            tagPill("✦ AI Rewrite")
                        }
                        Text("Highlight any text in any app → hold \(vm.hotkey.shortLabel) → tap Tab to switch the capsule to purple ✦ Command Mode → speak an instruction (e.g. \"Translate to natural English\", \"Summarize in 3 bullets\", \"Make it more polite\"). Release to replace the selection in place without pressing Enter.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                }
            }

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

    // MARK: - Tab 3: 青竹传音箱 (Transcript Inbox & Clipboard History)

    private var inboxView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) {
                sectionHeader(
                    eyebrow: L10n.t("inbox_eyebrow", lang: vm.uiLanguage),
                    title: L10n.t("inbox_title", lang: vm.uiLanguage),
                    subtitle: L10n.t("inbox_sub", lang: vm.uiLanguage)
                )
                Spacer()
                if vm.inboxSegment == 0 {
                    HStack(spacing: 8) {
                        Picker("Max", selection: Binding(
                            get: { vm.historyLimit },
                            set: { vm.setHistoryLimit($0) }
                        )) {
                            Text("50 条").tag(50)
                            Text("100 条").tag(100)
                            Text("200 条").tag(200)
                            Text("500 条").tag(500)
                        }
                        .labelsHidden()
                        .frame(width: 82)
                        .controlSize(.small)

                        if !vm.historyRecords.isEmpty {
                            Button("Clear", role: .destructive) { vm.clearHistory() }
                                .controlSize(.small)
                        }
                    }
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
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(vm.inboxSegment == 0 ? "Search transcripts…" : "Search clipboard history…", text: $vm.historySearch)
                    .textFieldStyle(.plain)
                if !vm.historySearch.isEmpty {
                    Button { vm.historySearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(cardSurface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(cardBorder, lineWidth: 1))

            if vm.inboxSegment == 0 {
                if vm.filteredHistory.isEmpty {
                    emptyStateCard(
                        icon: "waveform.and.mic",
                        title: vm.historyRecords.isEmpty ? "No dictations yet" : "No matching transcripts",
                        subtitle: "Hold \(vm.hotkey.shortLabel) anywhere to dictate, or double-tap for hands-free mode."
                    )
                } else {
                    LazyVStack(spacing: 9) {
                        ForEach(vm.filteredHistory) { record in
                            atelierCard(highlighted: false) {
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
                                        HStack(spacing: 7) {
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
                                            Text("\(record.latencyMs) ms").foregroundColor(goldAccent)
                                        }
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    HStack(spacing: 4) {
                                        if record.hasDistinctRawText {
                                            Button("Raw") { vm.copyRawHistoryRecord(record) }
                                                .controlSize(.small)
                                        }
                                        Button { vm.copyHistoryRecord(record) } label: {
                                            Image(systemName: vm.copiedRecordID == record.id ? "checkmark" : "doc.on.doc")
                                                .foregroundColor(vm.copiedRecordID == record.id ? statusGreen : .primary)
                                        }
                                        .controlSize(.small)
                                        Button { vm.deleteHistoryRecord(record.id) } label: {
                                            Image(systemName: "trash")
                                        }
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                if vm.filteredClipboardHistory.isEmpty {
                    emptyStateCard(
                        icon: "doc.on.clipboard",
                        title: "No clipboard history yet",
                        subtitle: "Your previous clipboard entries are safely archived here before every dictation paste."
                    )
                } else {
                    LazyVStack(spacing: 9) {
                        ForEach(vm.filteredClipboardHistory) { item in
                            atelierCard(highlighted: false) {
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.text)
                                            .font(.system(size: 12.5))
                                            .lineLimit(3)
                                            .textSelection(.enabled)
                                        HStack(spacing: 7) {
                                            Text(item.timestamp, style: .time)
                                            Text("•")
                                            Text(item.sourceLabel).foregroundColor(goldAccent)
                                        }
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    HStack(spacing: 4) {
                                        Button { vm.copyClipboardRecord(item) } label: {
                                            Image(systemName: vm.copiedClipboardID == item.id ? "checkmark" : "arrow.uturn.left.circle")
                                                .foregroundColor(vm.copiedClipboardID == item.id ? statusGreen : .primary)
                                        }
                                        .controlSize(.small)
                                        .help("Restore to system clipboard")
                                        Button { vm.deleteClipboardRecord(item.id) } label: {
                                            Image(systemName: "trash")
                                        }
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Preferences (3 Clean Sub-Views: Trigger & Audio | Voice Profile | Permissions)

    private var preferencesView: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader(
                eyebrow: L10n.t("prefs_eyebrow", lang: vm.uiLanguage),
                title: L10n.t("prefs_title", lang: vm.uiLanguage),
                subtitle: L10n.t("prefs_sub", lang: vm.uiLanguage)
            )

            Picker("", selection: $vm.preferencesSegment) {
                Text(L10n.t("seg_trigger", lang: vm.uiLanguage)).tag(0)
                Text(L10n.t("seg_profile", lang: vm.uiLanguage)).tag(1)
                Text(L10n.t("seg_perms", lang: vm.uiLanguage)).tag(2)
            }
            .pickerStyle(.segmented)

            switch vm.preferencesSegment {
            case 0:
                triggerAndAudioPrefsView
            case 1:
                voiceProfilePrefsView
            default:
                permissionsPrefsView
            }
        }
    }

    private var triggerAndAudioPrefsView: some View {
        VStack(spacing: 14) {
            // Unified App Interface Language
            atelierCard(highlighted: false) {
                HStack(spacing: 10) {
                    Text(L10n.t("ui_lang_label", lang: vm.uiLanguage))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { vm.uiLanguage },
                        set: { vm.selectUILanguage($0) }
                    )) {
                        ForEach(AppUILanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
            }

            atelierCard(highlighted: false) {
                VStack(alignment: .leading, spacing: 10) {
                    eyebrowLabel("PUSH-TO-TALK HOTKEY")
                    HStack(spacing: 8) {
                        ForEach(PushToTalkKey.allCases, id: \.rawValue) { key in
                            let selected = (vm.hotkey == key)
                            Button { vm.selectHotkey(key) } label: {
                                VStack(spacing: 4) {
                                    Text(key.shortLabel).font(.system(size: 14, weight: .bold))
                                    Text(key == .fn ? "Globe" : "Hold").font(.system(size: 10)).opacity(0.75)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 10).fill(selected ? emerald : surfaceTint.opacity(0.55)))
                                .foregroundColor(selected ? goldBright : .primary)
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? goldBright : cardBorder, lineWidth: selected ? 1.5 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("Hold for Push-to-Talk, double-tap to lock hands-free continuous dictation, or press Tab with text selected for ✦ Command Mode.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            atelierCard(highlighted: false) {
                VStack(alignment: .leading, spacing: 12) {
                    eyebrowLabel("DELIVERY & ACOUSTIC PIPELINE")

                    prefToggle(
                        title: "Auto-Press Enter after Insert (松手自动回车)",
                        subtitle: "Automatically presses Return after pasting into external input fields.",
                        isOn: Binding(get: { vm.autoPressEnter }, set: { vm.setAutoPressEnter($0) })
                    )
                    Divider()
                    prefToggle(
                        title: "Smart Per-App Profiles",
                        subtitle: "Suppresses accidental Enter in Terminals, IDEs (VS Code / Cursor / Xcode), and Docs/Mail while keeping instant send in Chat apps.",
                        isOn: Binding(get: { vm.smartAppProfilesEnabled }, set: { vm.setSmartAppProfiles($0) })
                    )
                    Divider()
                    prefToggle(
                        title: "Dual-Stage Live Preview",
                        subtitle: "Streams provisional text in the capsule while recording with Whisper / Cloud / LAN, then commits the final transcript.",
                        isOn: Binding(get: { vm.provisionalPreviewEnabled }, set: { vm.setProvisionalPreview($0) })
                    )
                    Divider()
                    prefToggle(
                        title: "Subtle Tactile Sound Feedback",
                        subtitle: "Plays a soft cue on start and completion.",
                        isOn: Binding(get: { vm.soundFeedbackEnabled }, set: { vm.setSoundFeedback($0) })
                    )
                }
            }
        }
    }

    private var voiceProfilePrefsView: some View {
        atelierCard(highlighted: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    eyebrowLabel("100% ON-DEVICE VOICE PROFILE")
                    Spacer()
                    if vm.learnedDictationCount > 0 || vm.voiceprintSamplesCount > 0 || vm.accentProfile != .standard {
                        Button("Reset Profile") { vm.resetLocalVoiceProfile() }
                            .controlSize(.small)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Custom Vocabulary (comma-separated names, brands, or tech terms)")
                        .font(.system(size: 12, weight: .medium))
                    TextField("e.g. VoiceInput, Cloudflare, Qwen3-ASR, DeepSeek", text: Binding(
                        get: { vm.customVocabulary },
                        set: { vm.saveCustomVocabulary($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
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
                     ? "Auto-learned locally (\(vm.learnedDictationCount) dictations): recurring tech terms & names are stored strictly on this Mac."
                     : "Auto-learned locally (\(vm.learnedDictationCount) dictations): " + vm.learnedTerms.joined(separator: ", "))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                Divider()

                Toggle(isOn: Binding(
                    get: { vm.voiceprintFilterEnabled },
                    set: { vm.setVoiceprintFilterEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Speaker Voiceprint Filter (本机声纹过滤旁人语音)")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(vm.voiceprintSamplesCount >= 3
                                 ? "Active · \(vm.voiceprintSamplesCount) samples"
                                 : "Calibrating \(vm.voiceprintSamplesCount)/3")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(vm.voiceprintSamplesCount >= 3 ? statusGreen : goldAccent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill((vm.voiceprintSamplesCount >= 3 ? statusGreen : goldAccent).opacity(0.14)))
                        }
                        Text("Learns your 18-D vocal fingerprint locally via Apple Accelerate and filters interrupting background speakers.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }
        }
    }

    private var permissionsPrefsView: some View {
        VStack(spacing: 14) {
            atelierCard(highlighted: false) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        eyebrowLabel("MACOS PRIVACY PERMISSIONS")
                        Spacer()
                        Button("Refresh") { vm.refreshPermissions() }.controlSize(.small)
                    }
                    permissionRow(
                        title: "Accessibility",
                        subtitle: "Required for global Push-to-Talk hotkey, Cmd+V paste, and Command Mode selection reading.",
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
                        subtitle: "Used for Apple Speech and Dual-Stage Live Provisional Preview.",
                        granted: vm.speechGranted,
                        anchor: "Privacy_SpeechRecognition",
                        promptAX: false
                    )
                }
            }

            // Software Update Checker Card
            atelierCard(highlighted: false) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("VoiceInput v\(UpdateChecker.currentVersion)")
                                .font(.system(size: 13.5, weight: .semibold))
                            tagPill("GitHub Releases")
                        }
                        switch vm.updateStatus {
                        case .idle:
                            Text("Check GitHub Releases for the latest macOS & Windows updates.")
                                .font(.system(size: 11)).foregroundColor(.secondary)
                        case .checking:
                            Text(L10n.t("checking_updates", lang: vm.uiLanguage))
                                .font(.system(size: 11)).foregroundColor(.secondary)
                        case .upToDate(let v):
                            Text("\(L10n.t("up_to_date", lang: vm.uiLanguage)) (v\(v))")
                                .font(.system(size: 11)).foregroundColor(statusGreen)
                        case .updateAvailable(let latest, _, _):
                            Text("New version v\(latest) available!")
                                .font(.system(size: 11, weight: .medium)).foregroundColor(goldAccent)
                        case .failed(let msg):
                            Text(msg).font(.system(size: 11)).foregroundColor(.red)
                        }
                    }
                    Spacer()
                    if case .updateAvailable(_, let url, _) = vm.updateStatus {
                        primaryButton(L10n.t("open_release", lang: vm.uiLanguage)) {
                            vm.openUpdateRelease(url)
                        }
                    } else {
                        Button(L10n.t("check_updates_btn", lang: vm.uiLanguage)) {
                            vm.checkForUpdates()
                        }
                        .controlSize(.small)
                        .disabled(vm.updateStatus == .checking)
                    }
                }
            }
        }
    }

    // MARK: - Reusable Vienna Secession Atelier Components

    private func sectionHeader(eyebrow: String, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            eyebrowLabel(eyebrow)
            Text(title)
                .font(.system(size: 24, weight: .bold, design: .serif))
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundColor(.secondary)
        }
    }

    private func eyebrowLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.4)
            .foregroundColor(goldAccent)
    }

    private func atelierCard<Content: View>(highlighted: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if highlighted {
                Rectangle()
                    .fill(gold)
                    .frame(height: 2)
            }
            content()
                .padding(16)
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurface))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(highlighted ? gold.opacity(0.65) : cardBorder, lineWidth: highlighted ? 1.25 : 1)
        )
    }

    private var activeBadge: some View {
        Text("Active ✓")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(statusGreen)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(statusGreen.opacity(0.14)))
    }

    private func tagPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(goldAccent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(gold.opacity(0.14)))
    }

    private func primaryButton(_ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(disabled ? .secondary : goldBright)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(disabled ? Color.secondary.opacity(0.15) : emerald))
                .overlay(Capsule().stroke(disabled ? Color.clear : gold.opacity(0.55), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func prefToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .medium))
                Text(subtitle).font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
        .toggleStyle(.switch)
    }

    private func emptyStateCard(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundColor(goldAccent.opacity(0.75))
            Text(title).font(.system(size: 13.5, weight: .medium))
            Text(subtitle).font(.system(size: 11.5)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(RoundedRectangle(cornerRadius: 12).fill(cardSurface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(cardBorder, lineWidth: 1))
    }

    private func secretKeyRow(
        label: String,
        placeholder: String,
        text: Binding<String>,
        revealed: Binding<Bool>,
        labelWidth: CGFloat = 64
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

            Button { revealed.wrappedValue.toggle() } label: {
                Image(systemName: revealed.wrappedValue ? "eye.slash" : "eye")
            }
            .controlSize(.small)

            Button { text.wrappedValue = "" } label: {
                Image(systemName: "xmark.circle")
            }
            .controlSize(.small)
        }
    }

    private func chipButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? emerald : surfaceTint.opacity(0.65))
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
                Text(title).font(.system(size: 13, weight: .medium))
                Text(subtitle).font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
            if granted {
                Text("Granted").font(.system(size: 11, weight: .medium)).foregroundColor(statusGreen)
            } else {
                Button("Open Settings") { vm.onOpenPrivacy?(anchor, promptAX) }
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
