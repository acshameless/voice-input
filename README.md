# VoiceInput

A lightweight macOS 14+ menu-bar voice input app built with Swift and Swift Package Manager.

Hold **`Fn`** to dictate anywhere on macOS, watch live streaming transcription in a floating capsule HUD, and release **`Fn`** to inject the text into the currently focused input field.

## Features

- **Push-to-Talk with `Fn` Key**: Global `CGEvent` tap monitors `Fn` press/release and suppresses the `Fn` event so macOS won't open the Emoji & Symbols picker. Holding `Fn` with another key (e.g. `Fn+Delete`, `Fn+Arrow`) cancels recording cleanly.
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
- **CJK-Safe Text Injection**: Detects active CJK input methods via Carbon `TISInputSource`, temporarily switches to an ASCII layout (`ABC`/`US`) before simulating `Cmd+V`, then restores both the original input source and original clipboard contents.
- **Conservative LLM Refinement (Optional)**: OpenAI-compatible `/chat/completions` integration for fixing obvious ASR / mixed Chinese-English phonetic errors (e.g. `配森→Python`, `杰森→JSON`) without rewriting correct text. Includes a `Refining...` HUD status, menu-bar enable/disable toggle, and a Settings window with Test & Save.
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

Download the latest `.dmg` or `.zip` from the [GitHub Releases](../../releases) page. Since builds are ad-hoc signed, if macOS Gatekeeper warns on first launch, run:

```bash
xattr -dr com.apple.quarantine /Applications/VoiceInput.app
```

## License

MIT
