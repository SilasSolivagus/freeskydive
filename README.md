<p align="center">
  <img src="./assets/banner-en.svg" width="100%" alt="FreeSkydive Hero Banner" />
</p>

<p align="center">
  <strong>English</strong> | <a href="./README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/SilasSolivagus/freeskydive/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/SilasSolivagus/freeskydive/ci.yml?branch=main&style=flat-square&labelColor=0b0b0d&label=CI" alt="CI Status" /></a>
  <a href="https://github.com/SilasSolivagus/freeskydive/releases/latest"><img src="https://img.shields.io/github/v/release/SilasSolivagus/freeskydive?style=flat-square&labelColor=0b0b0d&color=ff6b2c&label=Release" alt="Latest Release" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-18181b?style=flat-square&labelColor=0b0b0d" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/Platform-macOS%2014%2B%20Apple%20Silicon-18181b?style=flat-square&labelColor=0b0b0d" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Privacy-100%25%20Local%20Voice%20%26%20Zero%20Telemetry-18181b?style=flat-square&labelColor=0b0b0d" alt="100% Local Voice & Zero Telemetry" />
  <img src="https://img.shields.io/badge/Ecosystem-9--Tool%20stdio%20MCP-18181b?style=flat-square&labelColor=0b0b0d" alt="9-Tool stdio MCP" />
</p>

**FreeSkydive** is a free, open-source, macOS-native **full-duplex local voice and computer-use agent**. Speak naturally while your Mac acts on screen, steer or abort mid-flight without waiting for turns, highlight targets with capture-invisible rings, or mount the entire engine as a 9-tool **MCP Server** inside Claude Code, Codex, Cursor, or custom desktop assistants.

> **Lineage & Acknowledgments**: Inspired by the real-time desktop interaction paradigm of **OpenAI Skydive**, the pipelined full-duplex engineering of [`anfreshman/dsh-skydive`](https://github.com/anfreshman/dsh-skydive) (MIT), the visual precision and safety guardrails of [`YuyanYYt/AirCue`](https://github.com/YuyanYYt/AirCue) (Apache-2.0), and the holographic stage protocol of [`jaredrhod/barehands`](https://github.com/jaredrhod/barehands).

---

## Why FreeSkydive?

| Turn-Based Screenshot Agents | With FreeSkydive |
| :--- | :--- |
| **Frozen turn-taking**: Take a screenshot, wait 4 seconds, click wrong button, wait again. | **Speculative full-duplex**: Captures screen at `140ms` of speech onset; `Soft Barge-in` routes coughs (`ignore`), mid-flight corrections (`steer`), and instant halts (`stop`) at `0.065ms` P50 overhead. |
| **Expensive cloud voice streams**: Continuous WebRTC/Realtime audio bills burn quota even during silence or typing. | **0-cloud local voice stack**: 3-layer echo cancellation (`86.8 dB` ERLE) + `1.25s` physical keyboard noise gate + offline `SenseVoiceSmall` ONNX STT + interruptible local TTS. |
| **Coordinate drift & blind loops**: Wide-screen coordinates miss targets; agents click dead buttons 20 times in a row. | **14px crosshair & 3-step loop brake**: Auto-selects `pixel` vs `norm1000` per model, burns a red crosshair onto the next frame for visual self-correction, and halts after 3 stagnant repeats. |
| **Blind typing & risky clicks**: Custom-drawn chat apps (WeChat, Feishu) drop keystrokes or double-send; agents click destructive buttons unprompted. | **1:1 visual caret & voice safety brake**: Verifies a blinking caret before typing into zero-AX apps, separates draft from Enter, blacks out password apps, and pauses high-risk actions for voice or button confirmation. |

---

## 30-Second Quickstart

### Option 1: Download Prebuilt macOS App (`.dmg` / `.zip`)

1. Download **`FreeSkydive-v0.3.0-macos-arm64.dmg`** (or `.zip`) from [**GitHub Releases**](https://github.com/SilasSolivagus/freeskydive/releases/latest) and drag `FreeSkydive.app` into `/Applications` (requires Node.js `>= 22` and `uv` on your Mac).
2. Because open-source builds use an ad-hoc signature instead of a paid Apple Developer ID, clear Gatekeeper quarantine once on first launch:

```sh
xattr -cr /Applications/FreeSkydive.app && open /Applications/FreeSkydive.app
```

### Option 2: 1-Prompt AI Agent Auto-Install

Paste this single line into Claude Code, Codex, Cursor, or Antigravity on your Mac:

```text
Install, build, and verify https://github.com/SilasSolivagus/freeskydive following docs/INSTALL_AGENT.md
```

<details>
<summary><strong>Agent Auto-Install &amp; Onboarding Protocol (for AI Coding Agents)</strong></summary>

1. Read [`docs/INSTALL_AGENT.md`](./docs/INSTALL_AGENT.md). Verify macOS 14+ on Apple Silicon, Node.js `>= 22`, `uv`, and Xcode Command Line Tools (`swiftc`).
2. Clone the repository, run `./scripts/package-app.sh` to compile both Swift 6 binaries (`native-mac` and `app-mac`) and assemble `dist/FreeSkydive.app`.
3. Run `node orchestrator/bin/freeskydive.js doctor` and `node --test orchestrator/test/orchestrator.test.mjs` to verify health.
4. Ask the user which OpenAI-compatible vision model provider they prefer (DeepSeek, OpenAI, Gemini, or local Ollama). Write `~/.config/freeskydive/config.json` with `0600` permissions without echoing their API key to stdout.
5. Launch `open dist/FreeSkydive.app` and guide the user through macOS Accessibility, Screen Recording, and Microphone permissions.

</details>

### Option 3: 3-Line Terminal Build

```sh
git clone https://github.com/SilasSolivagus/freeskydive.git && cd freeskydive
./scripts/package-app.sh
open dist/FreeSkydive.app
```

---

## Core Capabilities

### 1. Native Menu Bar App & Capture-Invisible Floating Capsule (`app-mac/`)
- **Zero-Dock menu bar resident** (`LSUIElement = true`) with live status symbol, 1-click mic mute, `Do / Show-Only` mode switch, and system permission shortcuts.
- **Ultra-compact frosted-glass capsule**: Shows a live status dot, single-line transcript/reply, and an instant red **Stop** button. Automatically expands a **Confirm / Cancel** drawer when the high-risk safety brake triggers.
- **Invisible to AI capture**: Configured with `sharingType = .none` and explicit `ScreenCaptureKit` process exclusion so overlays never pollute the vision model's next screenshot.
- **Global hotkeys**: `Option + Space` toggles listening, `Ctrl + Option + Space` opens a floating text-steer bar, and `Esc` (or moving the physical mouse `> 150px`) triggers `< 1ms` human takeover.

### 2. Local Full-Duplex Voice & 3-Layer Echo Cancellation (`audio-daemon/`)
- **3-layer AEC**: Combines macOS hardware Voice Processing with a NumPy PBFDAF frequency-domain adaptive echo filter (`86.80 dB` ERLE in unit benchmarks) plus text-echo prefix stripping.
- **Physical keyboard typing gate**: Keystrokes from `native-mac` trigger a `1.25s` idle silence gate that feeds zeroed frames to Silero VAD so mechanical keyboards never false-wake the assistant, without cutting off active speech.
- **Lock-screen auto-mute**: Automatically mutes the microphone and aborts active tasks the instant macOS locks.

### 3. Precision Vision, Onset Timeline & Show-Me Annotations (`native-mac/` + `orchestrator/`)
- **14px-aligned capture & auto dual coordinates**: Aligns screenshots to 14-pixel multiples and auto-selects raw image pixels (`pixel` for DeepSeek, GLM, Ollama) or `0..1000` normalized coordinates (`norm1000` for OpenAI, Gemini, Qwen, Doubao).
- **Previous-click red crosshair**: Renders a high-contrast white-rimmed red crosshair at the last click location on the subsequent frame so the vision planner immediately spots and corrects coordinate offsets.
- **In-memory 5-frame onset timeline**: Maintains a deduplicated RAM-only ring buffer (never written to disk) to resolve temporal references such as *"click the popup that just flashed"*.
- **Multi-ID `Show me` annotations**: Draw click-through rings and boxes (`m1`, `m2`, ...) with independent TTLs in both `show` mode and normal `do` mode, and clear individual markers by ID.

### 4. Safety, Privacy & Zero-AX Custom Input Gates
- **Voice + UI confirmation brake**: Intercepts destructive shell commands (`rm -rf`, `sudo`, `diskutil erase`), payment/deletion buttons, and `Cmd+Delete`. Suspends execution and waits up to `15s` for voice (`"confirm"` / `"cancel"`) or capsule button approval. Hard-blocks private key or API token leaks (`sk-...`, `ghp_...`, JWTs).
- **Password-app privacy blackout**: Automatically blocks screen capture and wipes the RAM frame buffer whenever 1Password, Keychain Access, Bitwarden, KeePassXC, Dashlane, LastPass, or user-configured apps are frontmost.
- **Zero-AX visual caret gate**: For custom-drawn apps that expose no Accessibility text fields (such as WeChat or Feishu), captures two 1:1 Retina `160x80` crops `280ms` apart to verify a blinking vertical text caret before issuing a one-shot typing license, and blocks pressing `Enter` until a fresh frame verifies the typed draft.

### 5. 9-Tool MCP Server, Headless Stream & Barehands Bridge
- Run `node orchestrator/bin/freeskydive.js mcp` to expose `screen_capture`, `show_me_point`, `show_me_box`, `show_me_clear`, `desktop_act`, `voice_speak`, `session_status`, `confirm_action`, and `verify_caret` over standard JSON-RPC stdio.
- Stream live NDJSON state and bidirectional control commands via `freeskydive up --headless --control`, or sync real-time 64-band waveforms and halo states into `barehands` via `--barehands-dir`.

---

## Architecture & Measured Latency

<p align="center">
  <img src="./assets/pipeline-en.svg" width="100%" alt="FreeSkydive Three-Process Architecture" />
</p>

| Subsystem Metric | Measured Result (Apple Silicon M-Series) | Verification Suite |
| :--- | :--- | :--- |
| **Orchestrator duplex routing overhead** | **P50 `0.065 ms` / P95 `0.397 ms`** (100 rounds) | `freeskydive benchmark` |
| **Software PBFDAF echo cancellation** | **`86.80 dB` ERLE**, `1.000` double-talk correlation | `audio-daemon/test_daemon.py` |
| **Human mouse / `Esc` takeover latency** | **`< 1 ms`** (`0x46534B44` `FSKD` CGEvent tap) | `native-mac/test_native.mjs` |
| **14px screen + AX tree capture** | **`~180 - 260 ms`** (`1274x826` JPEG + interactive AX nodes) | `native-mac/test_native.mjs` |
| **Automated regression suite** | **23/23 Node + 5/5 Python + Live macOS smoke** | `./scripts/package-app.sh` |

---

## Configuration & CLI Reference

Settings saved from `FreeSkydive.app` are stored locally at `~/.config/freeskydive/config.json` with strict `0600` file permissions. Environment variables override file settings when present:

| Variable | Description | Default |
| :--- | :--- | :--- |
| `FREESKYDIVE_API_BASE` | OpenAI-compatible `/v1` endpoint | `http://localhost:11434/v1` |
| `FREESKYDIVE_API_KEY` | API bearer key (stored locally with `0600` mode) | *(empty)* |
| `FREESKYDIVE_MODEL` | Vision-capable planner model ID | `qwen2.5vl:7b` |
| `FREESKYDIVE_COORD_MODE` | `auto`, `pixel` (image `WxH`), or `norm1000` (`0..1000`) | `auto` |
| `FREESKYDIVE_PRIVACY_APPS` | Comma-separated extra bundle IDs or app names to block | Built-in password managers |
| `FREESKYDIVE_STT_DIR` | Local `SenseVoiceSmall` + `silero_vad` ONNX directory | `~/.dsh/speech-to-text/sensevoice/models` |

### CLI Commands

```sh
# Check Node 22, uv, swiftc, native binary, SenseVoiceSmall, and local Ollama
node orchestrator/bin/freeskydive.js doctor

# Launch packaged macOS menu bar & floating capsule app
node orchestrator/bin/freeskydive.js app

# Test capture-invisible Show-Me highlights from terminal
node orchestrator/bin/freeskydive.js point 600 350 "Click here"
node orchestrator/bin/freeskydive.js box 480 280 240 60 "Search input"

# Run one-shot desktop task (or --show for guide-only mode)
node orchestrator/bin/freeskydive.js do "Open Safari and search for Swift 6"
node orchestrator/bin/freeskydive.js do --show "Where is the Wi-Fi menu?"

# Start headless NDJSON event stream + stdin control channel
node orchestrator/bin/freeskydive.js up --headless --control

# Start standard 9-tool stdio MCP server
node orchestrator/bin/freeskydive.js mcp
```

### MCP Client Configuration (Claude Code / Cursor / Codex)

```json
{
  "mcpServers": {
    "freeskydive": {
      "command": "node",
      "args": ["/ABSOLUTE/PATH/TO/freeskydive/orchestrator/bin/freeskydive.js", "mcp"]
    }
  }
}
```

---

## Repository Layout

```text
freeskydive/
├── app-mac/        # Swift 6 AppKit + SwiftUI: menu bar host, floating capsule, hotkeys, 0600 settings
├── audio-daemon/   # Python 3.12 (uv): 3-layer AEC, keyboard gate, Silero VAD, SenseVoice STT, TTS
├── native-mac/     # Swift 6 daemon: 14px capture, crosshair, privacy guard, FSKD tap, caret, overlays
├── orchestrator/   # Node.js 22 (0 external deps): Soft Barge-in, coords, safety/loop brakes, CLI, MCP
├── scripts/        # package-app.sh & package-release.sh: builds FreeSkydive.app, DMG, ZIP & SHA256SUMS
└── docs/           # PROTOCOL.md (NDJSON contract) & INSTALL_AGENT.md (1-prompt AI installer)
```

---

## License

Released under the [MIT License](./LICENSE). Zero background telemetry; your screen frames, voice audio, and API credentials never touch any third-party server other than the model endpoint you configure.
