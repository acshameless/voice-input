# Changelog

All notable changes to VoiceInput will be documented in this file.

## Unreleased

### Fixed
- **State Machine & Session Isolation**: Added `DictationSessionController` with synchronous `.stopping` transition (preventing reentrant `Fn Up` double-refinement/double-injection), monotonic session generation checks across `SpeechRecognizerService` callbacks/cleanups, synchronized resource lifecycle under `stateQueue`, and guaranteed `isRecording` reset on startup failure.
- **Target Focus Binding**: Captures frontmost application PID at dictation start and cancels injection with a HUD/menu notice if focus switches during recognition or LLM refinement.
- **Fn Key Monitor**: Cancels active recording if the `CGEvent` tap is disabled while `Fn` is held, and cancels on `Fn + modifier` (`Shift`/`Cmd`/`Ctrl`/`Opt`) combos in addition to `Fn + keyDown`.
- **CJK-Safe Injection & Clipboard**: Restricts CJK detection to CJK languages/IMEs (no longer misclassifying Arabic/Hebrew layouts), verifies `TISSelectInputSource` success with `defer` restoration, snapshots clipboard immediately before writing, and skips restoring unreadable promised items.
- **Security & Privacy**: Migrated LLM API Key storage from plaintext `UserDefaults` to macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) with automatic legacy migration; enforced HTTPS for remote LLM endpoints (HTTP allowed only for loopback hosts).
- **UI & Feedback**: Added explicit menu-bar status and System Settings links for denied Microphone/Speech/Accessibility permissions; locked language switching while recording; cancelled stale LLM Settings test tasks on Save/edit/close; fixed HUD exit animation to start from live presentation transform and keep waveform visible until fade-out completes.
- **CI/CD & Packaging**: Validated SemVer release tags and passed versions via `env`, pinned GitHub Actions to commit SHAs, narrowed workflow permissions to least-privilege (`publish` job only holds `contents: write`), handled existing draft releases, updated `CFBundleVersion` per build, and bundled `LICENSE` in `.app`/`.zip`/`.dmg`.

## 0.0.1

### Added
- Global `Fn` key push-to-talk via `CGEvent` tap (suppresses Fn to prevent triggering the macOS Emoji & Symbols picker; cancels cleanly on Fn key combos).
- Streaming real-time speech recognition using Apple's Speech framework (`SFSpeechRecognizer` + `AVAudioEngine`), defaulting to Simplified Chinese (`zh-CN`) with menu-bar switching for `zh-CN`, `zh-TW`, `en-US`, `ja-JP`, and `ko-KR`.
- Frameless bottom-centered floating capsule HUD (`NSPanel` `.nonactivatingPanel` + `NSVisualEffectView` `.hudWindow`, 56px height, 28px corner radius) with a 5-bar real-time RMS audio waveform (`44×32px`), elastic transcript width (`160–560px`), spring entry, smooth resize, and scale exit animations.
- CJK-safe clipboard + `Cmd+V` text injection that temporarily switches CJK input sources to an ASCII layout during paste and restores both the original input source and clipboard contents afterward.
- Optional OpenAI-compatible LLM refinement with a strictly conservative ASR error-correction prompt, `Refining...` HUD state, menu-bar toggle, and Settings window (API Base URL, clearable API Key, Model, Test, and Save).
- `LSUIElement` menu-bar-only app bundle, SwiftPM build + `Makefile` (`build`/`run`/`install`/`clean`/`test`), and GitHub Actions macOS release workflow.
