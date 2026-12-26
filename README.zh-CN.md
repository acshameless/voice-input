<p align="center">
  <a href="README.md">English</a> |
  <strong>简体中文</strong> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.fr.md">Français</a>
</p>

# VoiceInput · 青竹传音符

为 **macOS 14+**（原生 SwiftUI / AppKit）与 **Windows 10/11**（原生 .NET 8 WPF）打造的极速、隐私优先语音输入法器。

🌐 **官网**：[https://voice.shameless.top/?lang=zh](https://voice.shameless.top/?lang=zh) · 📦 **下载发布版**：[GitHub Releases](https://github.com/acshameless/voice-input/releases/latest) · 📖 **深度指南**：[docs/GUIDE.md](docs/GUIDE.md)

按住 **`Fn`**（或自定义的 **`右 Option`** / **`右 Command`** / **`右 Ctrl`**）随时随地说话，在底部 46px 祖母绿烫金悬浮胶囊中实时查看 `vDSP` 声波，松手即刻智能标点并注入当前输入框。

---

## 核心特性

- **三宗多语种 ASR 引擎 + 多语段并行推理**：
  - **#1 千问 Qwen3-ASR（阿里云百炼 DashScope）** — 中/英/日/韩/法混说识别准确率榜首。
  - **#2 本地离线 Whisper Large v3 Turbo Q5** — 常驻 `whisper-server` + Apple Silicon Metal Flash-Attention，闲置 5 分钟自动休眠释放约 700 MB 内存；支持 **魔搭 ModelScope** / **HF-Mirror** / **Hugging Face** 三源一键下载。
  - **#3 极速云端 ASR** — 支持硅基流动 SenseVoiceSmall、Groq Whisper、OpenAI 及任意 OpenAI 兼容接口。
  - **多语段并行 Auto-Detect**：按自然停顿切分并并行推理，中英日韩法混说各自还原对应母语文字，速度提升 2x–5x。
- **录音棚级本机 `vDSP` 前端 + 声纹识别过滤旁人语音**：
  - 耗时 < 0.8ms 的本地 Apple Accelerate `vDSP` 处理：消除直流偏置、80 Hz 高通滤除低频嗡声、防削波自动增益（AGC）大幅提升轻声与远场识别率。
  - **100% 本地声纹过滤**：持续学习你的 18 维共振峰声纹，累计说话 3 次后自动激活，精准过滤旁人插话与背景人声。
- **多应用真并发听写**：
  - 上一条还在转录或 AI 精修时，可**立即再次按键**在当前应用或切换至另一应用开始新录音。
  - 每条会话独立焦点绑定（含 A→B→A 切窗保护）与串行粘贴锁，绝不误贴到错误窗口。
- **智能语气标点、松手自动回车与「青竹传音符」**：
  - 零延迟智能标点 + 本机瞬时技术词纠偏（即使关闭 LLM 也能秒修 `Python`、`JSON`、`Markdown`、`GitHub`、`DeepSeek` 等）。
  - 聚焦外部输入框时自动 CJK 切源粘贴并**自动回车发送**；非输入框或软件内仅复制剪贴板。
  - 切窗不丢字：自动保存至可编辑悬浮「青竹传音符」与 50 条可搜索本地历史记录。
- **保守 LLM 精修（可选，默认关闭）**：
  - 兼容 DeepSeek / Gemini / OpenAI / Ollama，严格只修同音错字不改写原意，内置 **0ms LRU 缓存**。

---

## 快速安装

### macOS 一行终端安装（自动校验 SHA-256）

```bash
curl -fsSL https://raw.githubusercontent.com/acshameless/voice-input/main/install.sh | sh
```

也可前往 [GitHub Releases](https://github.com/acshameless/voice-input/releases/latest) 直接下载 macOS `.dmg` 或 Windows `.zip` 安装包。

> **macOS 首次启动提示**：社区版本为本地自签名，如系统提示无法验证开发者，校验 SHA-256 后可执行：
> ```bash
> xattr -dr com.apple.quarantine /Applications/VoiceInput.app
> ```

---

## 隐私与资源占用

- **零遥测**：声纹向量、口音画像、高频词库与历史记录 100% 仅保存在本机。
- **系统级密钥加密**：API Key 仅存于 macOS 钥匙串或 Windows DPAPI，强制 HTTPS。
- **极低占用**：待机仅占 **~35 MB 内存 / 0% CPU**；本地 Whisper 闲置 5 分钟自动休眠。

## 开源协议

MIT — 详见 [LICENSE](LICENSE)。
