# VoiceInput Atelier for Windows 10 / 11

Native **.NET 8 WPF** edition of VoiceInput with the same **Vienna Secession Emerald & Gold** aesthetic and full feature parity:

- **Global Push-to-Talk Hotkey** (`WH_KEYBOARD_LL` — `Right Alt`, `Right Ctrl`, `Left Ctrl`, `F13`) with combo-key cancellation.
- **Frameless Floating Capsule HUD** (`WS_EX_NOACTIVATE` — never steals focus) with 5 real-time golden RMS waveform bars.
- **VAD Silence Trimming** + 16kHz PCM capture via `NAudio`.
- **Top 3 Benchmark Multilingual ASR**:
  1. **Qwen3-ASR** (`qwen3-asr-flash`, Alibaba DashScope)
  2. **Whisper Large v3 Turbo Q5** (Local offline via `whisper-cli.exe`, built-in downloader with **ModelScope / HF-Mirror / Hugging Face** mirrors)
  3. **SenseVoice Small / Groq Turbo / OpenAI / Custom**
- **Conservative LLM Refinement** (API keys encrypted with Windows DPAPI `ProtectedData`).
- **Dictation History**, **Custom Vocabulary**, and **Focus-Bound `Ctrl+V` Injection** with clipboard restoration.

## Build Locally on Windows

```powershell
dotnet publish windows/VoiceInput.Windows.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o dist-win
```

Output: `dist-win\VoiceInput.exe` (zero runtime dependencies, double-click to run in System Tray).
