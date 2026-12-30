# FreeSkydive

Free, open-source, macOS-first **full-duplex local voice + desktop computer-use agent** combining:
- **Real-time voice duplex with 3-layer echo cancellation & typing noise gate** (macOS hardware Voice Processing / NumPy PBFDAF software AEC + text-echo prefix stripping + idle `1.25s` physical keyboard noise suppression + lock-screen auto-mute + Chinese-first `SenseVoiceSmall` STT + sentence-streaming TTS).
- **Soft Barge-in orchestration & precision vision** (140ms speculative screen capture warmup + 14px-aligned frames + auto `pixel`/`norm1000` coordinate mapping + previous-click red crosshair feedback + in-memory 5-frame onset timeline recall + 3-way semantic routing: `ignore` / `steer` / `stop` & `retarget`).
- **macOS native hand, eye & safety guardrails** (Swift 6 `ScreenCaptureKit` + `AXUIElement` tree + `FSKD` hardware-fingerprinted `<1ms` human takeover + local high-risk confirmation brake + password-manager/lock-screen privacy firewall + zero-AX visual caret gate for custom-drawn apps like WeChat/Feishu + multi-ID **`Show me`** click-through screen-capture-invisible annotations).
- **Ecosystem ready**: standard 9-tool **MCP Server** (`freeskydive mcp`), `--headless` NDJSON event stream, and a `barehands` halo/waveform bridge.

## Architecture

```text
freeskydive/
├── audio-daemon/   # Python 3.12 (uv): AEC + Silero VAD + SenseVoice STT + streaming Chinese TTS
├── native-mac/     # Swift 6: screen capture + AX tree + FSKD <1ms guard + Show me overlay
├── orchestrator/   # Node.js 22: Soft Barge-in engine + 140ms warmup + CLI + MCP + barehands bridge
└── docs/           # PROTOCOL.md (NDJSON contract)
```

## Quick Start (macOS Apple Silicon)

```sh
# 1. Build Swift native daemon
./native-mac/build.sh

# 2. Check environment & permissions
node orchestrator/bin/freeskydive.js doctor

# 3. Test "Show me" overlay (click-through, invisible to capture)
node orchestrator/bin/freeskydive.js point 500 300 "测试高亮"

# 4. Run headless duplex stream or MCP server
node orchestrator/bin/freeskydive.js up --headless
node orchestrator/bin/freeskydive.js mcp
```

## License

MIT — see [LICENSE](LICENSE).
