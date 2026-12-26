# VoiceInput

A lightweight macOS 14+ menu-bar voice input app built with Swift and Swift Package Manager.

Hold **`Fn`** (or your chosen Push-to-Talk key such as **`Right ⌥`** / **`Right ⌘`**) to dictate anywhere on macOS, watch live streaming transcription in a floating capsule HUD, and release to inject the text into the currently focused input field.

📖 **完整工作原理与中文使用指南**：[docs/GUIDE.md](docs/GUIDE.md)

## Features

- **Push-to-Talk with `Fn` Key**: Global `CGEvent` tap monitors `Fn` press/release and suppresses the `Fn` event so macOS won't open the Emoji & Symbols picker. Holding `Fn` with any other key or modifier (including `Fn+Delete`, `Fn+Arrow`, `Fn+Shift`, `Fn+CapsLock`) cancels recording cleanly without injecting text. Synthetic keyboard events (including our own `Cmd+V`) are ignored so they never trigger false cancellation.
- **Multilingual Speech Recognition (Apple Speech / Local Offline Whisper / Cloud ASR)**: Defaults to **Auto-Detect (`auto`)**, with menu-bar & Settings language switching for:
  - Auto-Detect (`auto`)
  - Chinese (`zh-CN`)
  - English (`en-US`)
  - Japanese (`ja-JP`)
  - Korean (`ko-KR`)
  - French (`fr-FR`)
- **Floating Capsule HUD**:
  - Frameless `NSPanel` (`.nonactivatingPanel`) + `NSVisualEffectView` (`.hudWindow`), 56px height, 28px corner radius, bottom-centered.
  - 5-bar real-time RMS audio waveform (`44×32px`) with `[0.5, 0.8, 1.0, 0.75, 0.55]` bar weights, 40% attack / 15% release envelope, and ±4% per-bar jitter.
  - Elastic transcript label (`160–560px`) with 0.35s spring entry, 0.25s smooth resize, and 0.22s scale exit animations.
- **Focus-Bound, CJK-Safe Text Injection**:
  - Binds the target frontmost application PID when dictation starts (fail-closed if no frontmost app is detected) and observes app activation changes throughout the session. If focus switches away at any point during recognition or LLM refinement (including A→B→A or right before paste), injection is cancelled instead of pasting into an unintended window.
  - Detects active CJK input methods via Carbon `TISInputSource`, temporarily switches to an ASCII layout (`ABC`/`US`) before simulating `Cmd+V`, then restores the original input source.
  - Text is briefly placed on the system clipboard (`NSPasteboard.general`) during `Cmd+V` injection (~220ms). Original clipboard contents are restored afterward **provided no other application modified the clipboard during snapshot or injection and all original clipboard items were readable**.
- **Conservative LLM Refinement (Optional, Disabled by Default)**:
  - OpenAI-compatible `/chat/completions` integration for fixing obvious ASR / mixed Chinese-English phonetic errors (e.g., `配森→Python`, `杰森→JSON`) with both a conservative system prompt and runtime output guards (rejecting truncated `finish_reason="length"` responses, chatty wrappers, code fences, and excessive length deviations). Because refinement depends on the configured model, subtle rewrites cannot be guaranteed 100% impossible; any rejected or failed response automatically falls back to the raw transcription.
  - Includes a `Refining...` HUD status, menu-bar enable/disable toggle, and a Settings window with Test & Save (API Key can be fully cleared).
- **Menu-Bar Only (`LSUIElement`)**: No Dock icon, background-first design.

## Privacy & Data Flow

- **Apple Speech Recognition**: VoiceInput uses macOS `SFSpeechRecognizer` without forcing on-device-only mode (`requiresOnDeviceRecognition` defaults to `false`). Depending on macOS version, selected language, and downloaded offline models, Apple's Speech framework may process audio either on-device or via Apple's servers under Apple's privacy policy.
- **Optional LLM Refinement**: Disabled by default. When enabled and configured, the full transcribed text and your Bearer API Key are sent to your configured API Base URL (defaults to `https://api.openai.com/v1`). Remote endpoints must use **HTTPS** (`http://` is permitted only for local loopback hosts `localhost` / `127.0.0.1` / `::1`), and unsafe or cross-origin HTTP redirects are blocked. Your API Key is stored in the macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).

## Requirements

- **macOS 14.0+**
  - **Prebuilt Releases**: Built for **Apple Silicon (`arm64`)**.
  - **Intel (`x86_64`)**: Supported by building natively from source via `make build`.
- Permissions granted in **System Settings → Privacy & Security**:
  - **Accessibility** (for global `Fn` key monitoring and `Cmd+V` injection)
  - **Microphone** (for audio capture)
  - **Speech Recognition** (for Apple Speech streaming transcription)

## Build & Install

```bash
# Build signed build/VoiceInput.app for the host architecture
make build

# Build and launch
make run

# Install to /Applications/VoiceInput.app
make install

# Run unit tests
make test

# Clean build artifacts
make clean
```

## Download Prebuilt Releases (Apple Silicon)

Download the latest `VoiceInput-v*-macOS-arm64.dmg` (or `.zip`) and `SHA256SUMS.txt` from the [GitHub Releases](../../releases) page, and verify integrity before opening:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

> **Signing note**: Community release builds are currently ad-hoc signed (`codesign --sign -`) rather than Apple Developer ID notarized. If you prefer not to bypass Gatekeeper, build from source with `make build`. If you have verified the SHA-256 checksum of a downloaded release and macOS Gatekeeper blocks first launch, you can explicitly clear the quarantine attribute on the installed app:
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/VoiceInput.app
> ```

## License

MIT — see [LICENSE](LICENSE).
