import Foundation

/// Unified App Interface Language across Menu Bar, Settings, and HUD (EN / ZH / JA / KO / FR).
public enum AppUILanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case en = "en"
    case zhHans = "zh-Hans"
    case ja = "ja"
    case ko = "ko"
    case fr = "fr"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .en: return "English"
        case .zhHans: return "简体中文"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .fr: return "Français"
        }
    }

    public static var defaultLanguage: AppUILanguage {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
        if preferred.hasPrefix("zh") { return .zhHans }
        if preferred.hasPrefix("ja") { return .ja }
        if preferred.hasPrefix("ko") { return .ko }
        if preferred.hasPrefix("fr") { return .fr }
        return .en
    }
}

/// Centralized, zero-mixed-language UI string catalog for VoiceInput.
public enum L10n {
    public static var current: AppUILanguage { AppSettings.shared.uiLanguage }

    public static func t(_ key: String, lang: AppUILanguage? = nil) -> String {
        let l = lang ?? current
        return table[key]?[l] ?? table[key]?[.en] ?? key
    }

    private static let table: [String: [AppUILanguage: String]] = [
        // Brand & Sidebar
        "brand_sub": [.en: "VOICE ATELIER", .zhHans: "青竹传音符", .ja: "音声アトリエ", .ko: "보이스 아틀리에", .fr: "ATELIER VOCAL"],
        "tab_engine": [.en: "Voice Engine", .zhHans: "语音引擎", .ja: "音声エンジン", .ko: "음성 엔진", .fr: "Moteur Vocal"],
        "tab_ai": [.en: "AI & Commands", .zhHans: "AI 精修与指令", .ja: "AI補正とコマンド", .ko: "AI 교정 및 명령", .fr: "IA & Commandes"],
        "tab_inbox": [.en: "Inbox", .zhHans: "青竹传音箱", .ja: "受信箱", .ko: "인박스", .fr: "Boîte Vocale"],
        "tab_prefs": [.en: "Preferences", .zhHans: "偏好设置", .ja: "環境設定", .ko: "환경설정", .fr: "Préférences"],

        // Menu Bar
        "menu_rec_lang": [.en: "Recognition Language", .zhHans: "识别语种", .ja: "認識言語", .ko: "인식 언어", .fr: "Langue de dictée"],
        "menu_ai_refine": [.en: "AI Refinement", .zhHans: "AI 保守精修", .ja: "AI 保守補正", .ko: "AI 보수 교정", .fr: "Affinage IA"],
        "menu_inbox": [.en: "Transcript Inbox & Clipboard", .zhHans: "青竹传音箱（点击即复制）", .ja: "履歴＆クリップボード", .ko: "기록 및 클립보드", .fr: "Historique & Presse-papiers"],
        "menu_clipboard_header": [.en: "Clipboard History", .zhHans: "── 剪贴板历史（点击恢复）──", .ja: "── クリップボード履歴 ──", .ko: "── 클립보드 기록 ──", .fr: "── Presse-papiers ──"],
        "menu_open_inbox": [.en: "Open Full Inbox…", .zhHans: "打开完整青竹传音箱…", .ja: "すべての履歴を開く…", .ko: "전체 기록 열기…", .fr: "Ouvrir l'historique…"],
        "menu_settings": [.en: "Settings…", .zhHans: "设置…", .ja: "設定…", .ko: "설정…", .fr: "Réglages…"],
        "menu_check_updates": [.en: "Check for Updates…", .zhHans: "检查更新…", .ja: "アップデートを確認…", .ko: "업데이트 확인…", .fr: "Vérifier les mises à jour…"],
        "menu_about": [.en: "About VoiceInput", .zhHans: "关于 VoiceInput", .ja: "VoiceInput について", .ko: "VoiceInput 정보", .fr: "À propos de VoiceInput"],
        "menu_quit": [.en: "Quit VoiceInput", .zhHans: "退出 VoiceInput", .ja: "VoiceInput を終了", .ko: "VoiceInput 종료", .fr: "Quitter VoiceInput"],
        "menu_empty": [.en: "No records yet", .zhHans: "暂无记录", .ja: "履歴はまだありません", .ko: "기록 없음", .fr: "Aucun enregistrement"],

        // Voice Engine Categories
        "cat_ondevice": [.en: "On-Device", .zhHans: "本机离线", .ja: "オンデバイス", .ko: "온디바이스", .fr: "Local"],
        "cat_ondevice_sub": [.en: "Offline & Free", .zhHans: "完全离线 · 免费", .ja: "オフライン・無料", .ko: "오프라인 무료", .fr: "Hors-ligne gratuit"],
        "cat_cloud": [.en: "Cloud API", .zhHans: "云端引擎", .ja: "クラウド API", .ko: "클라우드 API", .fr: "API Cloud"],
        "cat_cloud_sub": [.en: "Qwen3 / Groq / OpenAI", .zhHans: "千问 / 硅基 / Groq", .ja: "Qwen3 / Groq 等", .ko: "Qwen3 / Groq 등", .fr: "Qwen3 / Groq / OpenAI"],
        "cat_lan": [.en: "LAN Local ASR", .zhHans: "局域网本地 ASR", .ja: "LAN ローカル ASR", .ko: "LAN 로컬 ASR", .fr: "ASR Réseau Local"],
        "cat_lan_sub": [.en: "Home / Office GPU", .zhHans: "局域网算力节点", .ja: "ローカル GPU サーバー", .ko: "사내/가정 GPU 노드", .fr: "Serveur GPU local"],

        // Section Headers
        "engine_eyebrow": [.en: "SPEECH RECOGNITION", .zhHans: "语音识别引擎", .ja: "音声認識エンジン", .ko: "음성 인식 엔진", .fr: "RECONNAISSANCE VOCALE"],
        "engine_title": [.en: "Voice Engine", .zhHans: "语音引擎", .ja: "音声エンジン", .ko: "음성 엔진", .fr: "Moteur Vocal"],
        "engine_sub": [
            .en: "Choose how your voice is transcribed: On-Device offline models, Cloud APIs, or a local LAN ASR server.",
            .zhHans: "选择语音转写方式：本机离线模型、云端大模型 API，或局域网内自建的本地 ASR 服务。",
            .ja: "文字起こし方式を選択：オンデバイスモデル、クラウド API、または LAN 内ローカル ASR サーバー。",
            .ko: "음성 변환 방식을 선택하세요: 온디바이스 오프라인, 클라우드 API 또는 로컬 LAN ASR 서버.",
            .fr: "Choisissez votre moteur : modèles locaux hors-ligne, API cloud ou serveur ASR en réseau local."
        ],
        "rec_lang_eyebrow": [.en: "RECOGNITION LANGUAGE", .zhHans: "识别语种", .ja: "認識言語", .ko: "인식 언어", .fr: "LANGUE DE DICTÉE"],
        "ai_eyebrow": [.en: "INTELLIGENCE LAYER", .zhHans: "智能后处理", .ja: "AI ポスト処理", .ko: "AI 후처리", .fr: "INTELLIGENCE IA"],
        "ai_title": [.en: "AI Refinement & Voice Commands", .zhHans: "AI 精修与语音指令", .ja: "AI 補正と音声コマンド", .ko: "AI 교정 및 음성 명령", .fr: "Affinage IA & Commandes"],
        "ai_sub": [
            .en: "Conservatively fix homophones & tech terms, or highlight text and press Tab while speaking to rewrite in place.",
            .zhHans: "保守修正同音错字与技术术语；或在任意应用中选中文本后按住热键再按 Tab，语音指令原地改写。",
            .ja: "同音異義語や専門用語のみを保守的に補正。テキスト選択中に Tab を押すと音声コマンドで直接書き換えできます。",
            .ko: "동음이의어와 기술 용어만 보수적으로 교정하거나, 텍스트 선택 후 Tab을 눌러 음성 명령으로 즉시 수정합니다.",
            .fr: "Corrigez les homophones sans reformuler, ou sélectionnez du texte et appuyez sur Tab en parlant pour le réécrire."
        ],
        "inbox_eyebrow": [.en: "TRANSCRIPT INBOX & CLIPBOARD", .zhHans: "转写记录与剪贴板历史", .ja: "文字起こし＆クリップボード", .ko: "받아쓰기 및 클립보드", .fr: "HISTORIQUE & PRESSE-PAPIERS"],
        "inbox_title": [.en: "Transcript Inbox", .zhHans: "青竹传音箱", .ja: "受信箱", .ko: "인박스", .fr: "Boîte Vocale"],
        "inbox_sub": [
            .en: "Compare Raw vs. Refined transcripts or restore any archived clipboard entry in one click.",
            .zhHans: "支持对比原始转写与精修终版，并可随时一键恢复被保留的历史剪贴板内容。",
            .ja: "原文と補正後の比較、および過去のクリップボード履歴をワンクリックで復元できます。",
            .ko: "원본과 교정본을 비교하고 이전 클립보드 기록을 원클릭으로 복원할 수 있습니다.",
            .fr: "Comparez le texte brut et affiné ou restaurez n'importe quel élément du presse-papiers en un clic."
        ],
        "prefs_eyebrow": [.en: "PREFERENCES & SYSTEM", .zhHans: "偏好、隐私与更新", .ja: "環境設定とシステム", .ko: "환경설정 및 시스템", .fr: "PRÉFÉRENCES & SYSTÈME"],
        "prefs_title": [.en: "Preferences", .zhHans: "偏好设置", .ja: "環境設定", .ko: "환경설정", .fr: "Préférences"],
        "prefs_sub": [
            .en: "Configure interface language, hotkey trigger, acoustic pipeline, on-device voice profile, permissions, and updates.",
            .zhHans: "统一管理软件界面语言、触发热键、输入策略、本机语音画像、系统权限与版本更新。",
            .ja: "UI 言語、ショートカットキー、音声処理、ローカル音声プロファイル、権限、アップデートを管理します。",
            .ko: "인터페이스 언어, 단축키, 오디오 파이프라인, 로컬 음성 프로필, 권한 및 업데이트를 관리합니다.",
            .fr: "Configurez la langue de l'interface, le raccourci, le profil vocal local, les autorisations et les mises à jour."
        ],

        // Preferences Segments & Controls
        "seg_trigger": [.en: "General & Trigger", .zhHans: "通用与热键", .ja: "一般とキー", .ko: "일반 및 단축키", .fr: "Général & Clavier"],
        "seg_profile": [.en: "Voice Profile", .zhHans: "本机语音画像", .ja: "音声プロファイル", .ko: "음성 프로필", .fr: "Profil Vocal"],
        "seg_perms": [.en: "Permissions & Updates", .zhHans: "权限与更新", .ja: "権限と更新", .ko: "권한 및 업데이트", .fr: "Autorisations & MàJ"],
        "ui_lang_label": [.en: "Interface Language", .zhHans: "界面语言", .ja: "表示言語", .ko: "인터페이스 언어", .fr: "Langue de l'interface"],
        "check_updates_btn": [.en: "Check for Updates", .zhHans: "检查更新", .ja: "アップデートを確認", .ko: "업데이트 확인", .fr: "Vérifier les mises à jour"],
        "checking_updates": [.en: "Checking GitHub Releases…", .zhHans: "正在检查 GitHub 最新版本…", .ja: "最新バージョンを確認中…", .ko: "최신 버전 확인 중…", .fr: "Vérification en cours…"],
        "up_to_date": [.en: "You're up to date", .zhHans: "当前已是最新版本", .ja: "最新バージョンです", .ko: "최신 버전입니다", .fr: "Vous êtes à jour"],
        "open_release": [.en: "Download Update", .zhHans: "前往下载更新", .ja: "アップデートをダウンロード", .ko: "업데이트 다운로드", .fr: "Télécharger la mise à jour"],

        // LAN Card
        "lan_title": [.en: "LAN Local ASR Server", .zhHans: "局域网本地 ASR 模型服务", .ja: "LAN ローカル ASR サーバー", .ko: "LAN 로컬 ASR 서버", .fr: "Serveur ASR Réseau Local"],
        "lan_sub": [
            .en: "Connect to a Whisper / FunASR / vLLM audio server running on your local machine or another GPU computer on your LAN.",
            .zhHans: "连接部署在本机或局域网 GPU 电脑上的本地 ASR 模型服务（Whisper / FunASR 等 OpenAI 兼容接口），免本机发热且零云端费用。",
            .ja: "自宅やオフィスの LAN 上にある GPU マシンの Whisper / FunASR サーバーに接続します。",
            .ko: "로컬 네트워크(LAN)의 GPU PC에서 실행 중인 Whisper / FunASR 서버에 연결합니다.",
            .fr: "Connectez-vous à un serveur Whisper / FunASR hébergé sur votre réseau local."
        ],
        "scan_lan": [.en: "Scan LAN", .zhHans: "扫描局域网", .ja: "LAN をスキャン", .ko: "LAN 스캔", .fr: "Scanner le LAN"]
    ]
}
