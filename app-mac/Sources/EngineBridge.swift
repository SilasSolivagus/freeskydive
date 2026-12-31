import AppKit
import Combine
import Foundation

@MainActor
final class EngineBridge: ObservableObject {
    @Published var state: String = "disconnected"
    @Published var micMuted: Bool = false
    @Published var mode: String = "do"
    @Published var privacyLocked: Bool = false
    @Published var subtitle: String = "待命"
    @Published var confirmReason: String? = nil
    @Published var connected: Bool = false
    @Published var lastError: String? = nil

    private var process: Process?
    private var stdinPipe: Pipe?
    private var readBuffer = Data()

    var isBusy: Bool {
        ["listening", "thinking", "speaking", "acting", "confirming"].contains(state)
    }

    var stateLabel: String {
        if !connected { return "未连接" }
        if privacyLocked { return "隐私锁定" }
        switch state {
        case "listening": return "聆听"
        case "thinking": return "思考"
        case "speaking": return "播报"
        case "acting": return "执行"
        case "confirming": return "待确认"
        default: return micMuted ? "已静音" : "待命"
        }
    }

    var statusSymbolName: String {
        if !connected { return "waveform.slash" }
        if privacyLocked { return "lock.shield.fill" }
        if confirmReason != nil { return "exclamationmark.triangle.fill" }
        if micMuted { return "mic.slash.fill" }
        switch state {
        case "listening": return "mic.fill"
        case "thinking", "acting": return "sparkles"
        case "speaking": return "waveform"
        default: return "waveform.circle.fill"
        }
    }

    private func resolveNodePath() -> String {
        let home = NSHomeDirectory()
        let candidates = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "\(home)/.volta/bin/node",
            "\(home)/.local/bin/node",
            "/usr/bin/node"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return "/usr/bin/env"
    }

    private func resolveCliScript() -> URL? {
        let fm = FileManager.default
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent("engine/orchestrator/bin/freeskydive.js")
            if fm.fileExists(atPath: bundled.path) { return bundled }
            let pointer = res.appendingPathComponent("engine_root.txt")
            if let raw = try? String(contentsOf: pointer, encoding: .utf8) {
                let root = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let linked = URL(fileURLWithPath: root).appendingPathComponent("orchestrator/bin/freeskydive.js")
                if fm.fileExists(atPath: linked.path) { return linked }
            }
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent("orchestrator/bin/freeskydive.js")
        if fm.fileExists(atPath: cwd.path) { return cwd }
        let execSibling = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("orchestrator/bin/freeskydive.js")
        if let execSibling, fm.fileExists(atPath: execSibling.path) { return execSibling }
        return nil
    }

    func start(with config: AppConfig) {
        stop()
        guard let script = resolveCliScript() else {
            lastError = "未找到引擎入口"
            subtitle = "未找到引擎"
            return
        }
        let node = resolveNodePath()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: node)
        var args: [String] = []
        if node == "/usr/bin/env" { args.append("node") }
        args.append(contentsOf: [script.path, "up", "--headless", "--control"])
        if config.mockMode { args.append("--mock") }
        proc.arguments = args

        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        let extraPath = "\(home)/.local/bin:\(home)/.cargo/bin:\(home)/.volta/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPath + ":" + (env["PATH"] ?? "")
        if !config.apiBase.isEmpty { env["FREESKYDIVE_API_BASE"] = config.apiBase }
        if !config.apiKey.isEmpty { env["FREESKYDIVE_API_KEY"] = config.apiKey }
        if !config.model.isEmpty { env["FREESKYDIVE_MODEL"] = config.model }
        if !config.coordMode.isEmpty { env["FREESKYDIVE_COORD_MODE"] = config.coordMode }
        if !config.privacyApps.isEmpty { env["FREESKYDIVE_PRIVACY_APPS"] = config.privacyApps }
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.standardError

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor [weak self] in
                self?.consume(chunk)
            }
        }
        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.process === proc else { return }
                self.connected = false
                self.state = "disconnected"
                self.confirmReason = nil
                self.subtitle = "引擎已停止"
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.stdinPipe = inPipe
            self.connected = true
            self.lastError = nil
            self.state = "idle"
            self.subtitle = "待命"
        } catch {
            self.lastError = error.localizedDescription
            self.subtitle = "启动失败"
            self.connected = false
        }
    }

    func stop() {
        if let proc = process {
            stdinPipe?.fileHandleForWriting.closeFile()
            if proc.isRunning { proc.terminate() }
        }
        process = nil
        stdinPipe = nil
        readBuffer.removeAll()
        connected = false
        state = "disconnected"
        confirmReason = nil
    }

    func send(_ payload: [String: Any]) {
        guard let pipe = stdinPipe,
              let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var line = data
        line.append(10)
        try? pipe.fileHandleForWriting.write(contentsOf: line)
    }

    func toggleMic() {
        send(["cmd": "set_mic_muted", "muted": !micMuted])
    }

    func setMode(_ newMode: String) {
        send(["cmd": "set_mode", "mode": newMode])
    }

    func injectText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        subtitle = trimmed
        send(["cmd": "inject_text", "text": trimmed])
    }

    func confirmAction(_ approved: Bool) {
        confirmReason = nil
        send(["cmd": "confirm_action", "approved": approved])
    }

    func emergencyStop() {
        confirmReason = nil
        subtitle = "已急停"
        send(["cmd": "stop"])
    }

    func clearAnnotations() {
        send(["cmd": "clear_annotations"])
    }

    private func consume(_ data: Data) {
        readBuffer.append(data)
        while let newline = readBuffer.firstIndex(of: 10) {
            let lineData = readBuffer.subdata(in: 0..<newline)
            readBuffer.removeSubrange(0...newline)
            guard !lineData.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
            handleEvent(obj)
        }
    }

    private func handleEvent(_ msg: [String: Any]) {
        guard let event = msg["event"] as? String else { return }
        switch event {
        case "session.state":
            if let s = msg["state"] as? String { state = s }
            if let m = msg["micMuted"] as? Bool { micMuted = m }
            if let md = msg["mode"] as? String { mode = md }
            if let p = msg["privacyLocked"] as? Bool { privacyLocked = p }
            if state == "idle" && confirmReason == nil && subtitle.isEmpty { subtitle = "待命" }
        case "transcript.final":
            if let t = msg["text"] as? String, !t.isEmpty { subtitle = t }
        case "response.text.done":
            if let t = msg["text"] as? String, !t.isEmpty { subtitle = t }
        case "action.confirm_required":
            confirmReason = (msg["reason"] as? String) ?? "高危操作"
            subtitle = "需确认"
        case "action.confirm_resolved":
            confirmReason = nil
        case "loop.detected":
            subtitle = "重复操作已暂停"
        case "privacy.state":
            if let locked = msg["locked"] as? Bool {
                privacyLocked = locked
                if locked { subtitle = "隐私保护中" }
            }
        case "takeover":
            confirmReason = nil
            subtitle = "人工接管"
        case "control.error":
            if let e = msg["error"] as? String { lastError = e; subtitle = e }
        default:
            break
        }
    }
}
