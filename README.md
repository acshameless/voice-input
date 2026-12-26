<p align="center">
  <strong>English</strong> |
  <a href="README.zh-CN.md">简体中文</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.fr.md">Français</a>
</p>

# VoiceInput · 青竹传音符

Ultra-fast, privacy-first push-to-talk voice input for **macOS 14+** (SwiftUI / AppKit) and **Windows 10/11** (.NET 8 WPF).

🌐 **Website**: [https://voice.shameless.top](https://voice.shameless.top) · 📦 **Releases**: [GitHub Releases](https://github.com/acshameless/voice-input/releases/latest)

Hold **`Fn`** (or your chosen Push-to-Talk key such as **`Right ⌥`** / **`Right ⌘`** / **`Right Ctrl`**) to dictate anywhere, watch live `vDSP` waveform feedback in a sleek floating capsule HUD, and release to inject punctuated, refined text into the focused input field.

---

## Key Features

- **Top-3 Multilingual ASR Deck + Parallel Clause Decoding**:
  - **#1 Qwen3-ASR (Alibaba DashScope)** — top-ranked multilingual & code-switching accuracy across EN / ZH / JA / KO / FR.
  - **#2 Local Offline Whisper Large v3 Turbo Q5** — resident `whisper-server` with Apple Silicon Metal Flash-Attention, 5-minute idle auto-sleep (reclaims ~700 MB RAM), and one-click model downloads from **ModelScope**, **HF-Mirror**, or **Hugging Face**.
  - **#3 Ultra-Fast Cloud ASR** — SiliconFlow SenseVoiceSmall, Groq Whisper, OpenAI, or any OpenAI-compatible `/audio/transcriptions` server.
  - **Parallel Multi-Clause Auto-Detect**: Splits natural pauses and dispatches clauses in parallel so mixed-language speech (e.g. English + Chinese + Japanese + Korean + French) decodes 2x–5x faster without collapsing into a single language.
- **On-Device Studio `vDSP` Front-End & Speaker Voiceprint Filter**:
  - Zero-allocation PCM capture with `< 0.8ms` Apple Accelerate `vDSP` processing: DC offset removal, 80 Hz high-pass filter (strips AC hum & fan rumble), and peak-safe Automatic Gain Control (AGC).
  - **100% Local Speaker Voiceprint**: Learns your 18-dimensional acoustic voiceprint locally after 3 dictations and automatically filters out interrupting background speakers before transcription.
- **True Concurrent Multi-App Dictation**:
  - Press your hotkey again immediately even while the previous dictation is still transcribing or refining — in the **same app** or after switching to **another app**.
  - Per-session focus binding (including A→B→A detection) and serialized CJK-safe pasting ensure text never lands in the wrong window.
- **Smart Punctuation, Auto-Enter & Floating Draft Pad**:
  - Zero-latency tone/pause punctuation (`SmartPunctuator`) and instant local tech-term correction (`Python`, `JSON`, `Markdown`, `GitHub`, `DeepSeek`, etc.) even when LLM is disabled.
  - Optional **Auto-Press Enter** after pasting into external input fields (automatically disabled inside VoiceInput or non-text elements, copying to clipboard only).
  - Hover-to-edit **Floating Draft Pad (青竹传音符)** with 2.4s synced auto-dismiss + 50 searchable local history entries.
- **Conservative LLM Refinement (Optional, Off by Default)**:
  - OpenAI-compatible `/chat/completions` (DeepSeek, Gemini, OpenAI, Ollama, Custom) with a strict conservative prompt, runtime anti-rewrite guard, and **0ms LRU cache** for repeated phrases.

---

## Quick Install

### macOS (Apple Silicon, One-Line Terminal Install)

```bash
curl -fsSL https://raw.githubusercontent.com/acshameless/voice-input/main/install.sh | sh
```

Or download `VoiceInput-v*-macOS-arm64.dmg` (or `VoiceInput-v*-Windows-x64.zip` for Windows 10/11) from [GitHub Releases](https://github.com/acshameless/voice-input/releases/latest) and verify `SHA256SUMS.txt`:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

> **macOS Gatekeeper note**: Community builds are ad-hoc signed (`codesign --sign -`). After verifying the SHA-256 checksum, if Gatekeeper blocks first launch, run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/VoiceInput.app
> ```

---

## Build from Source

### macOS 14+ (Swift Package Manager)

```bash
make build    # Build signed build/VoiceInput.app
make run      # Build and launch
make install  # Install to /Applications/VoiceInput.app
make test     # Run unit tests
make clean    # Clean build artifacts
```

### Windows 10/11 (.NET 8 WPF)

```powershell
cd windows
dotnet publish VoiceInput.Windows.csproj -c Release -r win-x64 --self-contained false
```

---

## Privacy & Resource Footprint

- **Zero Telemetry**: Your voiceprint, local accent/dialect profile, recurring vocabulary, and dictation history stay 100% on your device.
- **OS-Native Secret Storage**: API keys are stored exclusively in **macOS Keychain** or **Windows DPAPI**, with strict HTTPS enforcement and cross-origin redirect blocking.
- **Featherweight Footprint**: Idles at **~35 MB RAM / 0% CPU**. Resident Local Whisper auto-sleeps after 5 minutes idle to reclaim ~700 MB RAM/VRAM.
- **Minimum Requirements**:
  - Cloud / Apple Speech: macOS 14+ or Windows 10/11, 2-core CPU, 50 MB disk.
  - Local Offline Whisper: Apple Silicon (M1+) or 4-core CPU, 8 GB RAM, 600 MB disk.

## License

MIT — see [LICENSE](LICENSE).
