# FreeSkydive AI Agent Auto-Install & Calibration Guide

This document is written for local AI coding assistants (Claude Code, Codex, Cursor, Antigravity) helping a user install, configure, and verify **FreeSkydive** on macOS.

## Hard Safety Rules for the Assisting Agent
1. **Never ask the user to paste an API key into chat.** Always create `~/.config/freeskydive/config.json` with an empty `apiKey` (or let the user type it directly inside the `FreeSkydive.app` Settings window) and enforce `chmod 600 ~/.config/freeskydive/config.json`.
2. **Preserve existing config.** If `~/.config/freeskydive/config.json` already exists, read non-sensitive fields (`apiBase`, `model`, `coordMode`) without printing `apiKey`.

---

## Step 1: Preflight Check
Verify the machine meets requirements:
- macOS 14.0+ on Apple Silicon (`uname -m` == `arm64`)
- Node.js `>= 22` (`node -v`)
- `uv` (`uv --version`)
- Xcode Command Line Tools (`swiftc --version`)

## Step 2: Build & Run Automated Verification
From the repository root:

```sh
./scripts/package-app.sh
node --test orchestrator/test/orchestrator.test.mjs
cd audio-daemon && uv run python -m unittest -v test_daemon.py && cd ..
node orchestrator/bin/freeskydive.js doctor
```

If the user wants live microphone voice input (beyond text steer and MCP mode), install `sounddevice` inside `audio-daemon`:

```sh
cd audio-daemon && uv pip install sounddevice && cd ..
```

## Step 3: Configure Vision Provider (Without Touching Secrets)
Ask the user which OpenAI-compatible vision model they plan to use and set the matching coordinate mode:
- **DeepSeek / GLM / Local Ollama** -> `coordMode: "pixel"`
- **OpenAI / Gemini / Qwen / Doubao** -> `coordMode: "norm1000"`

Initialize `~/.config/freeskydive/config.json` (if absent) with `chmod 600`, leaving `apiKey` empty for the user to fill in via the menu bar Settings window (`FreeSkydive icon -> 模型与权限设置`).

## Step 4: Launch & Verify Permissions
1. Run `open dist/FreeSkydive.app`.
2. Test a non-destructive screen highlight:
   ```sh
   node orchestrator/bin/freeskydive.js point 500 320 "Calibration Check"
   ```
3. Remind the user to grant **Accessibility**, **Screen Recording**, and **Microphone** permissions in **System Settings -> Privacy & Security** (accessible in 1 click from the FreeSkydive Settings window).
4. Report a concise summary of: build status, test suite results, `doctor` output, coordinate mode, and permission status.
