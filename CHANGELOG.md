# Changelog

All notable changes to VoiceInput will be documented in this file.

## 0.9.0

### Added
- **Windows 10 / 11 Native Edition (.NET 8 WPF)**: Full feature parity with macOS, packaged as a self-contained single-file `VoiceInput-v0.9.0-Windows-x64.zip` (`VoiceInput.exe`) with `WH_KEYBOARD_LL` global Push-to-Talk, `NAudio` 16kHz PCM capture, Atelier floating HUD, Settings center, DPAPI secret storage, and resident `whisper-server.exe` support.
- **Top 3 Benchmark Multilingual ASR Deck**:
  1. `#1` **Qwen3-ASR** (`qwen3-asr-flash` / `paraformer-v2`, Alibaba DashScope)
  2. `#2` **Local Offline Whisper Large v3 Turbo (Q5)** with Apple Silicon Metal Flash-Attention, 5-minute idle auto-sleep, and 1-click mirror downloads (**ModelScope 魔搭 / HF-Mirror / Hugging Face**)
  3. `#3` **SenseVoice Small / Groq Whisper Turbo / OpenAI / Custom**
- **Auto-Detect Language & Multi-Clause Code-Switching**: Default `Auto-Detect` across Chinese, English, Japanese, Korean & French, with pause-based per-clause auto language detection (`splitByPauses`) for mixed-language dictation.
- **Smart Tone & Pause Punctuation**: Zero-latency linguistic punctuator (`SmartPunctuator`) inferring `，。？！` / `, . ? !` from pauses and spoken tone, plus conservative LLM punctuation & phonetic rescue.
- **Auto-Enter after External Paste + 「青竹传音符」 Draft Pad**: Automatically pastes and presses Return when focused in an external input field (toggleable in General); copies to clipboard only inside VoiceInput or non-text focus; shows editable, hover-pausing `2.4s` synchronized 「青竹传音符」 draft pad.
- **Native SwiftUI Atelier Settings Center**: Emerald & Gold Vienna Secession sidebar with Speech Models, LLM Refinement, searchable 50-item Dictation History, Custom Vocabulary, Local Adaptive Voice Profile (accent/dialect + auto-learned terms), visual Keycap Hotkey selector, and live macOS Privacy Permission health checks.

### Performance
- Pre-warmed audio graph with zero-allocation `AVAudioPCMBuffer` tap callback, Apple Accelerate `vDSP_rmsqv` SIMD RMS, pure `Int64` VAD silence trimming, 30fps HUD rendering, ephemeral no-disk-cache `URLSession`, and `ESC` instant cancel.

## 0.0.2

### Fixed
- **Cancellation & Clipboard Safety (P1)**: Checked `Task.isCancelled` and focus synchronously before any clipboard write or `Cmd+V` post (eliminating post-cancel injection), kept the 220ms post-paste retention & restoration phase uncancellable once `Cmd+V` is posted, verified `changeCount` around snapshot reads, and checked `setString`/`setData`/`writeObjects` return values.
- **Fail-Closed Focus Binding & A→B→A Detection (P1)**: Made focus binding fail-closed when frontmost PID is unavailable, observed `NSWorkspace.didActivateApplicationNotification` throughout the session to catch A→B→A switches, and re-verified focus synchronously immediately before `Cmd+V` (closing the 45ms CJK switch window).
- **Keychain Error Propagation & Atomic Settings Save (P1)**: Propagated `OSStatus` errors from `KeychainSecretStore`, restricted `SecItemAdd` fallback to `errSecItemNotFound`, persisted Keychain before updating Base URL/Model or clearing legacy `UserDefaults`, and displayed explicit save errors in Settings UI.
- **LLM Redirect Policy, Truncation & Output Guard (P1/P2/P3)**: Added `StrictRedirectDelegate` to block HTTP downgrades and cross-origin redirects; rejected `finish_reason="length"`/`"content_filter"` truncated outputs; added deterministic runtime conservative-output guard with raw-transcript fallback.
- **Fn Monitor & Event Tap Health (P2/P3)**: Tagged synthetic `Cmd+V` events and ignored synthetic `keyDown` events; added `Fn+CapsLock` combo cancellation; verified `CGEvent.tapIsEnabled` on startup and after `tapDisabled` recovery, surfacing monitor-inactive state in the menu bar.
- **Speech Terminal Latching & Error Cleanup (P2)**: Latched early final/error outcomes under `stateQueue` so `stopRecording` consumes them immediately without 2s timeout; stopped audio capture and reset session state immediately on fatal recognition errors during recording.
- **HUD & Notification Isolation (P3)**: Added `.hiding` state in `FloatingHUDPanel` so reentrant `hide()` never stops the waveform early; guarded LLM `catch` block against stale cancelled tasks polluting newer session notices.
- **Release & Docs Hardening (P2/P3)**: Enforced strict SemVer 2.0.0 validation, separated numeric `CFBundleShortVersionString` from prerelease suffixes, marked prerelease tags with `--prerelease`, prevented overwriting already-published release assets, documented Apple Speech network boundary and Apple Silicon vs Intel build expectations, and expanded automated test coverage.

## 0.0.1

### Added
- Global `Fn` key push-to-talk via `CGEvent` tap (suppresses Fn to prevent triggering the macOS Emoji & Symbols picker; cancels cleanly on Fn key combos).
- Streaming real-time speech recognition using Apple's Speech framework (`SFSpeechRecognizer` + `AVAudioEngine`), defaulting to Simplified Chinese (`zh-CN`) with menu-bar switching for `zh-CN`, `zh-TW`, `en-US`, `ja-JP`, and `ko-KR`.
- Frameless bottom-centered floating capsule HUD (`NSPanel` `.nonactivatingPanel` + `NSVisualEffectView` `.hudWindow`, 56px height, 28px corner radius) with a 5-bar real-time RMS audio waveform (`44×32px`), elastic transcript width (`160–560px`), spring entry, smooth resize, and scale exit animations.
- CJK-safe clipboard + `Cmd+V` text injection that temporarily switches CJK input sources to an ASCII layout during paste and restores both the original input source and clipboard contents afterward.
- Optional OpenAI-compatible LLM refinement with a strictly conservative ASR error-correction prompt, `Refining...` HUD state, menu-bar toggle, and Settings window (API Base URL, clearable API Key, Model, Test, and Save).
- `LSUIElement` menu-bar-only app bundle, SwiftPM build + `Makefile` (`build`/`run`/`install`/`clean`/`test`), and GitHub Actions macOS release workflow.
