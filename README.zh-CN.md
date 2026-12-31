<p align="center">
  <img src="./assets/banner-zh.svg" width="100%" alt="FreeSkydive 横幅" />
</p>

<p align="center">
  <a href="./README.md">English</a> | <strong>简体中文</strong>
</p>

<p align="center">
  <a href="https://github.com/SilasSolivagus/freeskydive/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/SilasSolivagus/freeskydive/ci.yml?branch=main&style=flat-square&labelColor=0b0b0d&label=CI" alt="CI 状态" /></a>
  <a href="https://github.com/SilasSolivagus/freeskydive/releases/latest"><img src="https://img.shields.io/github/v/release/SilasSolivagus/freeskydive?style=flat-square&labelColor=0b0b0d&color=ff6b2c&label=正式版" alt="最新版本" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/开源协议-MIT-18181b?style=flat-square&labelColor=0b0b0d" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/系统要求-macOS%2014%2B%20Apple%20Silicon-18181b?style=flat-square&labelColor=0b0b0d" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/隐私承诺-本地离线语音%20%C2%B7%20零遥测-18181b?style=flat-square&labelColor=0b0b0d" alt="本地离线语音 · 零遥测" />
  <img src="https://img.shields.io/badge/生态接入-9%20工具标准%20MCP-18181b?style=flat-square&labelColor=0b0b0d" alt="9 工具标准 MCP" />
</p>

**FreeSkydive** 是一款免费、开源、原生面向 macOS 的**全双工本地语音与桌面操控助手**。你可以直接开口让它看懂屏幕并替你操作，任务中途随时插话纠偏、动鼠标或按 `Esc` 毫秒级夺回控制权、用截屏隐身的发光圈高亮指引，也可以将它作为 **9 工具标准 MCP 服务** 一键挂载进 Claude Code、Codex、Cursor 或你自己的桌面智能体中。

> **技术渊源与致谢**：交互范式受 **OpenAI Skydive** 启发，工程上融合了 [`anfreshman/dsh-skydive`](https://github.com/anfreshman/dsh-skydive)（MIT）的异步流水线全双工调度、[`YuyanYYt/AirCue`](https://github.com/YuyanYYt/AirCue)（Apache-2.0）的 14px 红十字视觉校准与安全门控思想，以及 [`jaredrhod/barehands`](https://github.com/jaredrhod/barehands) 的空间光环状态协议。

---

## 为什么做 FreeSkydive？

| 传统截图回合制桌面 Agent | FreeSkydive 全双工本地架构 |
| :--- | :--- |
| **回合制傻等**：截一张图 → 等 4 秒 → 点歪了 → 再等下一轮，开口说句话还得等它干完。 | **140ms 抢跑采屏 + 软打断**：开口 `140ms` 后台已热采屏；咳嗽杂音零打断忽略，中途说“换成右边”热注入下一拍，说“停”毫秒级急停（中枢路由 P50 仅 `0.065ms`）。 |
| **云端实时语音烧钱又怕误触**：长开云端实时音视频流账单昂贵，敲机械键盘还老被误唤醒。 | **0 云端语音账单 + 敲击捂耳朵**：三层回声消除（`86.8 dB` ERLE）+ 空闲敲击键盘 `1.25s` 自动喂静音帧（不打断已开口人声）+ 本地 `SenseVoiceSmall` 中文识别。 |
| **宽屏老点偏、卡死狂循环**：不同模型坐标系混用导致偏移；点不开的按钮连点 20 次白烧额度。 | **14px 对齐 + 红十字自查 + 3 步防死循环**：按模型自动切换 `原图像素` 与 `0..1000` 千分比，下一帧自动烧录上次落点红十字辅助纠偏；连续 3 次同位置无进展自动停机汇报。 |
| **自绘应用盲打连发、高危误点**：微信/飞书读不到无障碍输入框容易盲输或连发；遇到删除/付款直接乱点。 | **1:1 视觉光标门控 + 高危语音刹车**：自绘窗口先验明闪烁光标再签发一次性打字许可，强制「输草稿 → 看图核验 → 回车发送」分步；高危操作暂停等语音或胶囊按钮确认，切入密码软件立刻闭眼清缓存。 |

---

## 30 秒快速上手

### 方式一：直接下载安装包（`.dmg` / `.zip`，免编译）

1. 前往 [**GitHub Releases**](https://github.com/SilasSolivagus/freeskydive/releases/latest) 下载 **`FreeSkydive-v0.3.0-macos-arm64.dmg`**（或 `.zip`），双击打开并将 `FreeSkydive.app` 拖入 `Applications`（需本机已装 Node.js `>= 22` 与 `uv`）。
2. 由于开源免费应用未购买商业 Apple 开发者证书（采用本地签名），首次打开前在终端执行一行命令放行系统隔离提示：

```sh
xattr -cr /Applications/FreeSkydive.app && open /Applications/FreeSkydive.app
```

### 方式二：发一句话让本机 AI 助手自动安装配置

把下面这句话直接发给本机的 Claude Code、Codex、Cursor 或 Antigravity：

```text
请阅读 docs/INSTALL_AGENT.md，帮我在本机编译安装 https://github.com/SilasSolivagus/freeskydive 并引导完成模型配置与权限自检
```

### 方式三：终端三行命令编译打开

```sh
git clone https://github.com/SilasSolivagus/freeskydive.git && cd freeskydive
./scripts/package-app.sh
open dist/FreeSkydive.app
```

---

## 核心特性一览

### 1. 原生 Mac 菜单栏应用 + 截屏隐身超紧凑悬浮胶囊（`app-mac/`）
- **纯菜单栏驻留**（不占 Dock 栏）：实时显示状态图标，一键开麦/静音、切换「动手模式 / 仅标注模式」、打开模型与权限设置。
- **磨砂玻璃悬浮小胶囊**：单行紧凑展示状态色点、实时字幕与红色**「急停」**按钮；触发高危操作刹车时，自动向下展开**「确认 / 取消」**双按钮条，动嘴说或动手点都能拍板。
- **AI 截屏自动隐身**：采用 `sharingType = .none` 与 `ScreenCaptureKit` 进程级过滤，人眼与录屏清晰可见，AI 自身截屏零遮挡。
- **全局快捷键**：`⌥ 空格` 开关聆听、`⌃⌥ 空格` 呼出悬浮文字插话条（支持任务中途打字纠偏）、`Esc`（或物理晃动鼠标 `> 150px`）`< 1ms` 立即夺回控制权。

### 2. 本地免费全双工语音 + 三层回声消除（`audio-daemon/`）
- **三层回声消除**：结合 macOS 硬件语音处理、NumPy 频域分块自适应滤波（PBFDAF，实测 `86.80 dB` 回声抑制比）与播报文本前缀剥离，外放播报时也能干净听清你的打断指令。
- **物理键盘防误触门控 + 锁屏静音**：空闲敲字自动触发 `1.25s` 静默保护，系统锁屏瞬间自动硬静音并中止任务。

### 3. 高精度视觉、起音时间轴回溯与多编号标注（`native-mac/` + `orchestrator/`）
- **14px 对齐 + 双坐标系自动识别**：DeepSeek / GLM / Ollama 自动使用 `原图像素 W×H`，OpenAI / Gemini / 千问 / 豆包自动使用 `0..1000` 千分比坐标，也可手动覆盖。
- **开口瞬间时间轴关键帧回溯**：纯内存去重缓存最近 5 帧画面变化（绝不落盘），说“点刚才弹出来的那个”时自动附带历史对照帧。
- **多编号 `Show me` 屏幕标注**：支持圆圈与矩形框多标注共存（`m1`、`m2`…），普通动手模式下也能边标边点，支持按编号精准擦除。

### 4. 本地安全刹车、密码软件闭眼与微信视觉光标门控
- **高危操作双通道确认刹车**：本地毫秒级拦截高危终端命令（`rm -rf`、`sudo` 等）、付款/转账/永久删除按钮及 `Cmd+Delete`；自动暂停并语音询问，15 秒内未确认自动放弃；检测到私钥或 API Token（`sk-...`、`ghp_...`、JWT）直接硬拦截防泄漏。
- **密码管理器隐私闭眼**：前台切入 1Password、钥匙串访问、Bitwarden、KeePassXC、Dashlane、LastPass 或自定义黑名单应用时，立即停止截屏并清空内存帧缓存。
- **零 AX 自绘输入框视觉光标门控**：针对微信、飞书等无标准辅助功能控件的界面，通过 `280ms` 双帧 1:1 局部像素差分确认存在闪烁光标才允许输入，并严禁同拍盲按回车，彻底杜绝盲输与重复发送。

### 5. 标准 9 工具 MCP 服务 + 无头事件流 + Barehands 桥接
- 执行 `node orchestrator/bin/freeskydive.js mcp` 即可通过标准 stdio 暴露 9 个工具：`screen_capture`、`show_me_point`、`show_me_box`、`show_me_clear`、`desktop_act`、`voice_speak`、`session_status`、`confirm_action`、`verify_caret`。

---

## 系统架构与实测指标

<p align="center">
  <img src="./assets/pipeline-zh.svg" width="100%" alt="FreeSkydive 多进程全双工架构图" />
</p>

| 核心指标 | Apple Silicon 真机实测值 | 验证入口 |
| :--- | :--- | :--- |
| **中枢双工路由延迟** | **P50 `0.065 ms` / P95 `0.397 ms`**（100 轮） | `freeskydive benchmark` |
| **软件自适应回声消除（PBFDAF）** | **`86.80 dB` ERLE**，双讲相关性 `1.000` | `audio-daemon/test_daemon.py` |
| **真人动鼠标 / 按 `Esc` 抢占接管** | **`< 1 ms`**（`0x46534B44` `FSKD` 硬件事件指纹） | `native-mac/test_native.mjs` |
| **14px 截屏 + 辅助功能控件树采集** | **`~180 - 260 ms`**（`1274×826` JPEG + 可交互节点） | `native-mac/test_native.mjs` |
| **自动化回归测试** | **23/23 Node + 5/5 Python + macOS 真机冒烟全过** | `./scripts/package-app.sh` |

---

## 配置项与命令行速查

在 `FreeSkydive.app`「模型与权限设置」中保存的配置会以 **`0600` 仅本人可读权限** 存放在 `~/.config/freeskydive/config.json`。命令行运行时也可用环境变量覆盖：

| 环境变量 | 说明 | 默认值 |
| :--- | :--- | :--- |
| `FREESKYDIVE_API_BASE` | OpenAI 兼容 `/v1` 接口地址 | `http://localhost:11434/v1` |
| `FREESKYDIVE_API_KEY` | 接口密钥（本机 `0600` 隔离保存） | *(空)* |
| `FREESKYDIVE_MODEL` | 视觉规划模型名称 | `qwen2.5vl:7b` |
| `FREESKYDIVE_COORD_MODE` | `auto` / `pixel`（原图像素）/ `norm1000`（千分比） | `auto` |
| `FREESKYDIVE_PRIVACY_APPS` | 附加隐私黑名单（逗号分隔应用名或 Bundle ID） | 内置常见密码管理器 |
| `FREESKYDIVE_STT_DIR` | 本地 `SenseVoiceSmall` + `silero_vad` 模型目录 | `~/.dsh/speech-to-text/sensevoice/models` |

### 常用命令

```sh
# 1. 环境与依赖体检
node orchestrator/bin/freeskydive.js doctor

# 2. 启动已打包的 macOS 菜单栏与悬浮胶囊应用
node orchestrator/bin/freeskydive.js app

# 3. 终端试玩截屏隐身的 Show-Me 屏幕高亮标注
node orchestrator/bin/freeskydive.js point 600 350 "点这里"
node orchestrator/bin/freeskydive.js box 480 280 240 60 "搜索框"

# 4. 单次执行桌面任务（加 --show 为只标不点引导模式）
node orchestrator/bin/freeskydive.js do "打开 Safari 搜索 Swift 6"
node orchestrator/bin/freeskydive.js do --show "Wi-Fi 开关在哪里？"

# 5. 启动无头双向 NDJSON 事件流或标准 9 工具 MCP 服务
node orchestrator/bin/freeskydive.js up --headless --control
node orchestrator/bin/freeskydive.js mcp
```

### 挂载到 Claude Code / Cursor / Codex（MCP 配置）

```json
{
  "mcpServers": {
    "freeskydive": {
      "command": "node",
      "args": ["/你的绝对路径/freeskydive/orchestrator/bin/freeskydive.js", "mcp"]
    }
  }
}
```

---

## 目录结构

```text
freeskydive/
├── app-mac/        # Swift 6 AppKit + SwiftUI：菜单栏宿主、超紧凑悬浮胶囊、全局热键、0600 配置窗
├── audio-daemon/   # Python 3.12 (uv)：三层 AEC、键盘防误触门控、Silero VAD、SenseVoice STT、TTS
├── native-mac/     # Swift 6 原生守护进程：14px 采帧、红十字、隐私黑名单、FSKD 急停、视觉光标、多标注
├── orchestrator/   # Node.js 22（零第三方依赖）：Soft Barge-in、双坐标系、安全与防死循环刹车、CLI、MCP
├── scripts/        # package-app.sh 与 package-release.sh：一键编译应用并生成 DMG / ZIP 安装包
└── docs/           # PROTOCOL.md（NDJSON 契约）与 INSTALL_AGENT.md（AI 助手一键安装指南）
```

---

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。100% 本地运行、零后台遥测；你的屏幕画面、麦克风音频与 API 密钥除发往你自己配置的模型接口外，绝不经过任何第三方服务器。
