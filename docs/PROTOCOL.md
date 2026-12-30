# FreeSkydive NDJSON IPC Protocol (v0.1)

All three local processes communicate over line-delimited JSON (`NDJSON`, UTF-8, `\n` terminated) on `stdin`/`stdout`. Diagnostic logs MUST go to `stderr` only.

---

## 1. `audio-daemon` (Python 3.12 · `uv`)

### Commands (`orchestrator -> audio-daemon` via `stdin`)
- `{"id": 1, "cmd": "ping"}`
- `{"id": 2, "cmd": "start", "aec": "auto|software|macos|off", "micMuted": false}`
- `{"id": 3, "cmd": "speak", "responseId": "r1", "sentence": "正在帮你打开浏览器。"}`
- `{"id": 4, "cmd": "stop_speaking", "responseId": "r1", "reason": "interrupted|cancelled"}`
- `{"id": 5, "cmd": "set_mic_muted", "muted": true}`
- `{"id": 6, "cmd": "suppress_typing", "durationMs": 1250}` (idle-only keyboard noise gate: feeds silence frames to VAD while `item` is idle; never interrupts active speech)
- `{"id": 7, "cmd": "shutdown"}`

### Events (`audio-daemon -> orchestrator` via `stdout`)
- `{"event": "ready", "aecMode": "software|macos|off", "sttEngine": "sensevoice|mock", "ttsEngine": "macos_say|sherpa|mock", "ts": 1234.5}`
- `{"id": 1, "ok": true, "ts": 1234.5}` (command ack)
- `{"event": "audio.level", "rms": 0.12, "ts": 1234.5}` (throttled ~15–20 Hz)
- `{"event": "vad.speech_started", "itemId": "u1", "ts": 1234.5}`
- `{"event": "vad.warmup_140ms", "itemId": "u1", "ts": 1234.64}` (triggers speculative frame capture in orchestrator)
- `{"event": "vad.speech_stopped", "itemId": "u1", "durationMs": 1250, "ts": 1235.8}`
- `{"event": "transcript.final", "itemId": "u1", "text": "打开浏览器", "inferMs": 180.2, "ts": 1236.0}`
- `{"event": "tts.started", "responseId": "r1", "sentence": "...", "ts": 1236.2}`
- `{"event": "tts.stopped", "responseId": "r1", "reason": "done|interrupted", "ts": 1238.0}`

---

## 2. `native-mac` (Swift 6 · `native-mac/bin/freeskydive-native`)

### Commands (`orchestrator -> native-mac` via `stdin`)
- `{"id": 1, "cmd": "ping"}`
- `{"id": 2, "cmd": "hash"}` → returns `{"id": 2, "ok": true, "hash": "...", "hammingDiff": 0, "ms": 45}`
- `{"id": 3, "cmd": "capture", "maxWidth": 1280, "quality": 75, "includeElements": true, "align14": true, "crosshair": {"x": 500, "y": 300}, "privacyApps": []}`
  → returns `{"id": 3, "ok": true, "width": 1274, "height": 826, "jpegBase64": "...", "elements": [...], "monitors": [...], "frontApp": {"bundleId": "...", "name": "...", "pid": 123}, "privacyBlocked": false, "ms": 220}`
  - When screen is locked or frontmost app matches the privacy blacklist, returns `{"id": 3, "ok": true, "privacyBlocked": true, "reason": "screen_lock|privacy_app", "frontApp": {...}}` with no image data and clears the timeline buffer.
- `{"id": 4, "cmd": "act", "action": "click|double_click|right_click|move|type|key|scroll|wait", "x": 500, "y": 300, "text": "...", "key": "return", "modifiers": ["cmd"]}`
  - All injected CGEvent mouse/keyboard events MUST carry userData fingerprint `0x46534B44` (`FSKD`).
- `{"id": 5, "cmd": "arm_guard", "moveThresholdPx": 150}` / `{"id": 6, "cmd": "disarm_guard"}`
  - When armed, any non-`FSKD` human mouse move > `moveThresholdPx` or `Esc` key immediately emits `{"event": "takeover", "reason": "mouse|esc", "ts": ...}` and blocks further `act` until re-armed.
- `{"id": 7, "cmd": "overlay_point", "x": 500, "y": 300, "radius": 28, "label": "点这里", "durationMs": 6000, "replace": false}` → returns `{"id": 7, "ok": true, "annotationId": "m1"}`
- `{"id": 8, "cmd": "overlay_box", "x": 400, "y": 260, "width": 160, "height": 44, "label": "搜索框", "durationMs": 6000, "replace": false}` → returns `{"id": 8, "ok": true, "annotationId": "m2"}`
- `{"id": 9, "cmd": "overlay_clear", "annotationId": "m1"}` (omit `annotationId` to clear all)
- `{"id": 10, "cmd": "overlay_status"}` → returns `{"id": 10, "ok": true, "active": true, "annotations": [{"id": "m1", ...}], "overlaySupported": true}`
  - Overlay windows MUST use `ignoresMouseEvents = true`, `level = .floating`, `sharingType = .none` (invisible to screen capture), and correctly convert CG global top-left coordinates (including negative multi-monitor coordinates) into Cocoa bottom-left screen frames.
- `{"id": 11, "cmd": "timeline_start", "intervalMs": 500, "maxFrames": 5}` / `{"id": 12, "cmd": "timeline_stop"}` / `{"id": 13, "cmd": "timeline_clear"}`
- `{"id": 14, "cmd": "timeline_snapshot", "aroundTs": 1234.5, "limit": 5}` → returns in-memory deduplicated rolling frames around speech onset (never written to disk).
- `{"id": 15, "cmd": "verify_caret", "x": 500, "y": 600, "sampleDelayMs": 280}` → returns `{"id": 15, "ok": true, "caretDetected": true, "kind": "blinked|appeared|none", "frontApp": {...}}`.

### Events (`native-mac -> orchestrator` via `stdout`)
- `{"event": "ready", "platform": "darwin", "monitors": [...], "permissions": {"accessibility": true, "screenRecording": true}, "overlaySupported": true}`
- `{"event": "takeover", "reason": "mouse|esc", "ts": 1234.5}`
- `{"event": "keyboard.activity", "ts": 1234.5}` (throttled physical key press notification, excluding `FSKD` injected keys)
- `{"event": "privacy.state", "locked": true, "reason": "screen_lock|privacy_app", "app": "...", "ts": 1234.5}`

---

## 3. `orchestrator` Headless Event Stream (`freeskydive up --headless`)

Emits one JSON object per line to `stdout`:
- `session.state`: `{"event": "session.state", "state": "idle|listening|thinking|speaking|acting|confirming|stopping", "micMuted": false, "takeover": false, "privacyLocked": false, "ts": ...}`
- `input.audio.level`: `{"event": "input.audio.level", "rms": 0.12, "ts": ...}`
- `transcript.final`: `{"event": "transcript.final", "itemId": "...", "text": "...", "route": "ignore|steer|stop|retarget|confirm|cancel|new", "ts": ...}`
- `response.text.delta` / `response.text.done`
- `pointer.show` / `pointer.clear`
- `computer.action` / `computer.action.result`
- `action.confirm_required` / `action.confirm_resolved`
- `privacy.state`
- `takeover`
