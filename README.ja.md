<p align="center">
  <a href="README.md">English</a> |
  <a href="README.zh-CN.md">简体中文</a> |
  <strong>日本語</strong> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.fr.md">Français</a>
</p>

# VoiceInput

**macOS 14+**（SwiftUI / AppKit）および **Windows 10/11**（.NET 8 WPF）向けの超高速・プライバシー重視プッシュトゥトーク音声入力アプリです。

🌐 **公式サイト**：[https://voice.shameless.top/?lang=ja](https://voice.shameless.top/?lang=ja) · 📦 **リリース**：[GitHub Releases](https://github.com/acshameless/voice-input/releases/latest)

**`Fn`**（または **`右 Option`** / **`右 Command`** / **`右 Ctrl`**）を長押しして話し、離すだけで句読点付きのテキストをフォーカス中の入力欄へ瞬時に入力します。

---

## 主な機能

- **Top-3 多言語 ASR エンジン & フレーズ並列推論**：
  - **#1 Qwen3-ASR (DashScope)** — 英語・中国語・日本語・韓国語・フランス語の混在発話で最高精度。
  - **#2 ローカルオフライン Whisper Large v3 Turbo Q5** — Apple Silicon Metal Flash-Attention 常駐サーバー、5分無操作で自動スリープ（約 700 MB メモリ解放）、ModelScope / HF-Mirror / Hugging Face からワンクリック取得。
  - **#3 超高速クラウド ASR** — SenseVoiceSmall、Groq Whisper、OpenAI 互換 API に対応。
- **オンデバイス `vDSP` 音声強化 & 話者声紋フィルタ**：
  - Apple Accelerate `vDSP` による DC オフセット除去・80 Hz ハイパス・ピーク安全 AGC を 0.8ms 未満で実行。
  - 3回の発話であなたの 18 次元声紋を端末内に学習し、周囲の割り込み音声を自動で除外します。
- **マルチアプリ並列ディクテーション**：
  - 前の発話が文字起こし・AI 補正中でも、すぐ次の録音を同じアプリまたは別のアプリで開始可能。
  - セッションごとのフォーカス保護と安全な IME 切替ペースト（任意の自動 Enter 送信対応）。
- **自動句読点・ドラフトパッド & 0ms LLM キャッシュ**：
  - ゼロ遅延の句読点補完、ローカル技術用語の即時補正、繰り返しフレーズの 0ms LRU キャッシュ、編集可能なドラフトパッドと50件のローカル履歴を搭載。

---

## インストール

### macOS（ターミナル1行インストール）

```bash
curl -fsSL https://raw.githubusercontent.com/acshameless/voice-input/main/install.sh | sh
```

Windows 版（`.zip`）および macOS 版（`.dmg`）は [GitHub Releases](https://github.com/acshameless/voice-input/releases/latest) からダウンロードできます。

## プライバシーと軽量設計

- 声紋データ・語彙・履歴は **100% 端末内保存**、テレメトリ一切なし。
- API キーは macOS Keychain / Windows DPAPI に暗号化保存（HTTPS 必須）。
- 待機時メモリ約 **35 MB / CPU 0%**。

## ライセンス

MIT — 詳細は [LICENSE](LICENSE) をご覧ください。
