# VoiceInput 工作原理与全功能使用指南

> 适用于 macOS 14.0+ 的轻量级菜单栏语音输入工具（Swift 原生开发，无 Dock 图标）。

---

## 一、整体工作原理

VoiceInput 采用**事件驱动 + 流式语音识别 + 焦点保护注入**的本地管线架构，完整一次听写的生命周期如下：

```text
[1] 按住热键 (Fn / Right ⌥ / Right ⌘ / ⌃)
       │  全局 CGEvent Tap 捕获 flagsChanged，记录当前前台应用 PID
       ▼
[2] 实时采集与流式识别 (AVAudioEngine + SFSpeechRecognizer)
       │  • 1024-sample PCM 缓冲区实时计算 RMS 音量 → 驱动 5 柱声波动画
       │  • 流式输出 partial transcript → 底部悬浮胶囊弹性展宽实时显示
       │  • 菜单栏图标变为红色呼吸动画，胶囊左侧红点脉冲闪烁
       ▼
[3] 松开热键 → 同步进入 .stopping 状态（防重入）
       │  • 停止麦克风采集并调用 endAudio()
       │  • 锁存/等待 Apple Speech 最终修正结果（最长 2.0s，超时降级使用最新 partial）
       ▼
[4] 可选：LLM 保守纠错 (OpenAI 兼容 /chat/completions)
       │  • 仅在开启且配置完整时触发；悬浮胶囊切换为蓝色脉冲 + "Refining..."
       │  • 保守系统提示词 + 运行时输出防护（拦截截断、代码块包裹、过度改写）
       │  • 任何网络/校验失败均自动回退原始转写，绝不丢话
       ▼
[5] 焦点校验 + CJK 安全注入 (TextInjector)
       │  • 校验前台应用 PID 全程未切走（含 A→B→A 检测与发键前同步复核）
       │  • 若当前为中/日/韩输入法，临时切换至 ABC/US 布局（45ms）防止输入法吞掉 Cmd+V
       │  • 写入剪贴板并发送带来源标记的 Cmd+V
       │  • 220ms 后恢复原输入法，并在剪贴板未被其他应用改动且原内容完整可读时恢复原剪贴板
       │  • 悬浮胶囊闪现绿色 "✓ Inserted" 后平滑退场
```

### 核心模块职责

| 模块 | 文件 | 职责说明 |
|---|---|---|
| 全局热键监听 | `FnKeyMonitor.swift` / `PushToTalkKey.swift` | 通过 `CGEvent.tapCreate` 监听 `flagsChanged` 与 `keyDown`；按住热键触发开始、松开触发结束；支持 `Fn` 事件抑制（防止弹出表情选择器）、组合键自动取消（含 `CapsLock`）、过滤自身与第三方合成按键事件，以及 `tapDisabled` 自动恢复检测。 |
| 会话状态机 | `DictationSessionController.swift` | 管理 `.idle` → `.recording` → `.stopping` → `.refining` 严格状态转换与递增 `sessionID`，彻底杜绝快速连按重入、旧会话迟到回调污染新会话，以及异步等待期间切换窗口导致的误注入。 |
| 流式语音识别 | `SpeechRecognizerService.swift` | 结合 `AVAudioEngine` 与 Apple `SFSpeechRecognizer`，支持 5 种语言、自动标点、实时 RMS 音量提取、终态锁存及异常时立即停麦清理。 |
| 悬浮胶囊与波形 | `FloatingHUDPanel.swift` / `WaveformView.swift` | 无边框 `NSPanel`（`.nonactivatingPanel`，不抢焦点）+ `NSVisualEffectView`（`.hudWindow`），高 56px、圆角 28px，含脉冲状态灯、44×32px 实时 5 柱声波和 160–560px 弹性字幕区。 |
| CJK 安全注入 | `TextInjector.swift` / `InputSourceManager.swift` | 精准识别 CJK 输入源（不误伤阿拉伯语/希伯来语等非 CJK 布局），临时切换 ASCII、安全粘贴、保护并恢复剪贴板与原输入法。 |
| LLM 纠错与密钥存储 | `LLMRefiner.swift` / `KeychainStore.swift` / `AppSettings.swift` | OpenAI 兼容接口调用，强制远程 HTTPS（仅 loopback 允许 HTTP）、拦截不安全或跨源重定向、检查 `finish_reason` 与保守输出防护；API Key 存储于 macOS Keychain。 |

---

## 二、如何判断软件是否正在工作（视觉与动画反馈）

为了让用户一眼分辨当前状态，VoiceInput 在**顶部菜单栏**与**屏幕底部悬浮胶囊**提供双重实时动画反馈：

| 当前状态 | 顶部菜单栏图标 | 屏幕底部悬浮胶囊 | 说明 |
|---|---|---|---|
| **待机（可听写）** | 黑白麦克风 `mic.fill` | 隐藏 | 点击菜单栏可见 `Hold <热键> to Dictate • <语言>` |
| **正在录音 / 听写中** | **红色闪烁** `record.circle.fill` ↔ `waveform.circle.fill` | 弹性弹出 + **红色脉冲圆点** + **5 柱实时声波跳动** + 实时字幕（`Listening...` → 实时文字） | 声音越大声波越高，安静时回落；证明麦克风与识别均在工作 |
| **LLM 润色中** | **蓝色** `sparkles` | **蓝色脉冲圆点** + 柔和波浪 + `Refining...` | 正在等待 LLM 返回纠错结果 |
| **注入成功** | 恢复黑白 `mic.fill` | **绿色圆点** + `✓ Inserted`（约 0.65 秒后缩放淡出） | 文本已成功粘贴至目标输入框 |
| **焦点切换 / 出错取消** | 恢复黑白 `mic.fill` | **橙色圆点** + 提示文案（如 `Focus changed — cancelled`） | 菜单栏同步记录 `Last notice` |
| **缺少系统权限 / 监听未激活** | **橙色** `mic.slash` | 若按键尝试录音会弹出橙色提示 | 点击菜单栏可直接跳转对应系统隐私设置 |

---

## 三、全功能使用指南

### 1. 首次权限配置（必须）

VoiceInput 需要以下三项 macOS 隐私权限（**系统设置 → 隐私与安全性**）：

1. **辅助功能（Accessibility）**：用于全局监听热键及模拟 `Cmd+V` 粘贴。
2. **麦克风（Microphone）**：用于采集语音输入。
3. **语音识别（Speech Recognition）**：用于调用 Apple Speech 实时转写。

> **排查技巧**：
> - 每次点击顶部菜单栏 VoiceInput 图标，都会**实时重新检测**全部权限状态。
> - 如果你之前安装了旧版本（ad-hoc 签名）后覆盖安装新版，系统设置里“辅助功能”的旧开关可能看起来是打开的，但实际绑定的是旧签名。此时在辅助功能里**先点 `-` 移除再重新添加 VoiceInput**（或终端运行 `tccutil reset Accessibility com.voiceinput.app` 后重新勾选），即可立即生效。

### 2. 切换按住说话热键（Push-to-Talk Key）

点击顶部菜单栏图标 → **Push-to-Talk Key**，支持 5 种热键（适配 MacBook 与 Mac mini 外接机械/Windows 键盘）：

- **Fn (Globe)**：MacBook / Apple 键盘默认推荐，已抑制 Fn 原生事件，不会误弹表情面板。
- **Right Option (⌥)**：外接键盘推荐（空格右侧 `Alt / Option`），单按不冲突。
- **Right Command (⌘)**：右侧 `Command / Win` 键。
- **Right Control (⌃)** / **Left Control (⌃)**：右侧或左侧 `Control` 键。

> **组合键防误触**：按住热键期间如果同时按下了其他普通键或修饰键（例如 `Fn+Delete`、`Fn+方向键`、`Fn+Shift`、`Fn+CapsLock`），VoiceInput 会立即取消本次录音且不注入任何文本。

### 3. 切换识别语言（Language）

点击顶部菜单栏图标 → **Language**，默认开启 **Auto-Detect（自动识别语种）**，也支持一键锁定常用语言：

- `Auto-Detect (Multilingual)` — `auto`（默认，自动识别多语种）
- `中文 (Chinese)` — `zh-CN`
- `English` — `en-US`
- `日本語 (Japanese)` — `ja-JP`
- `한국어 (Korean)` — `ko-KR`
- `Français (French)` — `fr-FR`

设置自动保存在 `UserDefaults`；录音与润色期间语言菜单会锁定，避免中途切换造成显示与实际识别语言不一致。

### 4. 配置 LLM 保守纠错（可选，默认关闭）

适合中英混说场景（例如自动将语音误识别的 `配森` → `Python`、`杰森` → `JSON`、`极特` → `Git`）：

1. 点击顶部菜单栏图标 → **LLM Refinement → Settings...**。
2. 填写三项配置：
   - **API Base URL**：支持任意 OpenAI 兼容接口（默认 `https://api.openai.com/v1`；远程强制 `https://`，仅本机 `localhost` / `127.0.0.1` / `::1` 如 Ollama 允许 `http://`）。
   - **API Key**：安全存储在 macOS Keychain 中；清空输入框并点 **Save** 即可彻底删除 Keychain 中的密钥。
   - **Model**：模型名称（默认 `gpt-4o-mini`）。
3. 点击 **Test** 验证连通性，点击 **Save** 保存（若 Keychain 写入失败会明确提示错误，不会出现“新地址 + 旧密钥”错配）。
4. 回到菜单栏 **LLM Refinement**，勾选 **Enable LLM Refinement** 即可启用。

### 5. 隐私与安全边界说明

- **Apple Speech**：使用系统 `SFSpeechRecognizer`，未强制仅离线模式；视语言与本机离线模型情况，音频可能在本机或 Apple 服务器处理。
- **LLM 纠错**：默认关闭；启用后仅将转写文本与 Bearer Key 发往你配置的端点，且禁止不安全降级或跨源重定向。
- **焦点保护**：听写期间若你切换到了其他窗口，即使最后又切回原窗口，VoiceInput 也会取消注入，防止口述内容误输入到错误应用或密码框。
- **剪贴板保护**：粘贴期间文本短暂进入剪贴板约 220ms，随后在未检测到其他应用新复制且原剪贴板内容完整可读的前提下自动恢复。

---

## 四、常用开发与安装命令

```bash
# 编译并生成已签名的 build/VoiceInput.app
make build

# 编译并直接启动
make run

# 安装到 /Applications/VoiceInput.app
make install

# 运行单元测试
make test

# 清理构建产物
make clean
```
