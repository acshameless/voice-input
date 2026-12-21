# VoiceInput

A lightweight macOS 14+ menu-bar voice input app built with Swift and Swift Package Manager.

Hold **`Fn`** to dictate anywhere on macOS, watch live streaming transcription in a floating capsule HUD, and release **`Fn`** to inject the text into the currently focused input field.

## Features

- **Push-to-Talk with `Fn` Key**: Global `CGEvent` tap monitors `Fn` press/release and suppresses the `Fn` event so macOS won't open the Emoji & Symbols picker. Holding `Fn` with another key or modifier (e.g., `Fn+Delete`, `Fn+Arrow`, `Fn+Shift`) cancels recording cleanly without injecting text.
- **Streaming Apple Speech Recognition**: Defaults to Simplified Chinese (`zh-CN`) out of the box, with menu-bar language switching for:
  - Simplified Chinese (`zh-CN`)
  - Traditional Chinese (`zh-TW`)
  - English (`en-US`)
  - Japanese (`ja-JP`)
  - Korean (`ko-KR`)
- **Floating Capsule HUD**:
  - Frameless `NSPanel` (`.nonactivatingPanel`) + `NSVisualEffectView` (`.hudWindow`), 56px height, 28px corner radius, bottom-centered.
  - 5-bar real-time RMS audio waveform (`44×32px`) with `[0.5, 0.8, 1.0, 0.75, 0.55]` bar weights, 40% attack / 15% release envelope, and ±4% per-bar jitter.
  - Elastic transcript label (`160–560px`) with 0.35s spring entry, 0.25s smooth resize, and 0.22s scale exit animations.
- **Focus-Bound, CJK-Safe Text Injection**:
  - Binds the target frontmost application PID when dictation starts; if focus switches to another app during recognition or LLM refinement, injection is cancelled instead of pasting into the wrong window.
  - Detects active CJK input methods via Carbon `TISInputSource`, temporarily switches to an ASCII layout (`ABC`/`US`) before simulating `Cmd+V`, then restores the original input source.
  - Text is briefly placed on the system clipboard (`NSPasteboard.general`) during `Cmd+V` injection (~220ms). Original clipboard contents are restored afterward **provided no other application modified the clipboard during injection and the original clipboard items were fully readable** (avoiding overwriting newer copies or incomplete promised data).
- **Conservative LLM Refinement (Optional, Disabled by Default)**:
  - OpenAI-compatible `/chat/completions` integration for fixing obvious ASR / mixed Chinese-English phonetic errors (e.g., `配森→Python`, `杰森→JSON`) without rewriting correct text.
  - **Privacy & Security**: Disabled by default. When enabled and configured, the full transcribed text and your Bearer API Key are sent to your configured API Base URL (defaults to `https://api.openai.com/v1`). Remote endpoints must use **HTTPS** (`http://` is permitted only for local loopback hosts such as `localhost` / `127.0.0.1` / `::1`). Your API Key is stored in the macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). If the LLM request fails, VoiceInput automatically falls back to injecting the raw transcription.
  - Includes a `Refining...` HUD status, menu-bar enable/disable toggle, and a Settings window with Test & Save (API Key can be fully cleared).
- **Menu-Bar Only (`LSUIElement`)**: No Dock icon, low footprint.

## Requirements

- macOS 14.0+ (Apple Silicon / Intel)
- Permissions granted in **System Settings → Privacy & Security**:
  - **Accessibility** (for global `Fn` key monitoring and `Cmd+V` injection)
  - **Microphone** (for audio capture)
  - **Speech Recognition** (for Apple Speech streaming transcription)

## Build & Install

```bash
# Build signed build/VoiceInput.app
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

## Download Prebuilt Releases

Download the latest `.dmg` or `.zip` and `SHA256SUMS.txt` from the [GitHub Releases](../../releases) page, and verify integrity before opening:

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
