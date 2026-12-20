# Changelog

All notable changes to VoiceInput will be documented in this file.

## 0.0.1

### Added
- Global `Fn` key push-to-talk via `CGEvent` tap (suppresses Fn to prevent triggering the macOS Emoji & Symbols picker; cancels cleanly on Fn key combos).
- Streaming real-time speech recognition using Apple's Speech framework (`SFSpeechRecognizer` + `AVAudioEngine`), defaulting to Simplified Chinese (`zh-CN`) with menu-bar switching for `zh-CN`, `zh-TW`, `en-US`, `ja-JP`, and `ko-KR`.
- Frameless bottom-centered floating capsule HUD (`NSPanel` `.nonactivatingPanel` + `NSVisualEffectView` `.hudWindow`, 56px height, 28px corner radius) with a 5-bar real-time RMS audio waveform (`44×32px`), elastic transcript width (`160–560px`), spring entry, smooth resize, and scale exit animations.
- CJK-safe clipboard + `Cmd+V` text injection that temporarily switches CJK input sources to an ASCII layout during paste and restores both the original input source and clipboard contents afterward.
- Optional OpenAI-compatible LLM refinement with a strictly conservative ASR error-correction prompt, `Refining...` HUD state, menu-bar toggle, and Settings window (API Base URL, clearable API Key, Model, Test, and Save).
- `LSUIElement` menu-bar-only app bundle, SwiftPM build + `Makefile` (`build`/`run`/`install`/`clean`/`test`), and GitHub Actions macOS release workflow.
