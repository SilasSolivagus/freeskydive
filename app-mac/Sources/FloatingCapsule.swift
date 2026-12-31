import AppKit
import SwiftUI

struct CapsuleContentView: View {
    @ObservedObject var engine: EngineBridge

    private var dotColor: Color {
        if !engine.connected { return .gray }
        if engine.privacyLocked { return .red }
        if engine.confirmReason != nil { return .yellow }
        switch engine.state {
        case "listening": return .blue
        case "thinking": return .purple
        case "acting": return .orange
        case "speaking": return .green
        default: return engine.micMuted ? .secondary : .teal
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
                Text(engine.subtitle)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 220, alignment: .leading)
                Spacer(minLength: 4)
                if engine.isBusy {
                    Button("急停") { engine.emergencyStop() }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                } else {
                    Button(engine.micMuted ? "开麦" : "静音") { engine.toggleMic() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            if let reason = engine.confirmReason {
                Divider()
                HStack(spacing: 8) {
                    Text(reason)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button("取消") { engine.confirmAction(false) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("确认") { engine.confirmAction(true) }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(minWidth: 260, maxWidth: 360)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}

@MainActor
final class FloatingCapsuleController {
    private let panel: NSPanel
    private let engine: EngineBridge

    var isVisible: Bool { panel.isVisible }

    init(engine: EngineBridge, config: AppConfig) {
        self.engine = engine
        let hosting = NSHostingView(rootView: CapsuleContentView(engine: engine))
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.sharingType = .none
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting
        self.panel = panel
        positionPanel(config: config)
    }

    private func positionPanel(config: AppConfig) {
        if let x = config.capsuleX, let y = config.capsuleY {
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            return
        }
        if let screen = NSScreen.main?.visibleFrame {
            let x = screen.maxX - 340
            let y = screen.maxY - 64
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    func saveOrigin(into config: inout AppConfig) {
        config.capsuleX = panel.frame.origin.x
        config.capsuleY = panel.frame.origin.y
    }
}

struct PromptInputView: View {
    @State private var text: String = ""
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("输入指令或纠偏内容", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .onSubmit {
                    let value = text
                    text = ""
                    onSubmit(value)
                }
            Button("发送") {
                let value = text
                text = ""
                onSubmit(value)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
        )
        .onExitCommand(perform: onCancel)
    }
}

@MainActor
final class PromptPanelController {
    private var panel: NSPanel?
    private let onSubmit: (String) -> Void

    init(onSubmit: @escaping (String) -> Void) {
        self.onSubmit = onSubmit
    }

    func toggle() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        let p = panel ?? makePanel()
        self.panel = p
        if let screen = NSScreen.main?.visibleFrame {
            let x = screen.midX - 210
            let y = screen.maxY - 120
            p.setFrameOrigin(NSPoint(x: x, y: y))
        }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 48),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.sharingType = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: PromptInputView(
            onSubmit: { [weak self] text in
                self?.panel?.orderOut(nil)
                self?.onSubmit(text)
            },
            onCancel: { [weak self] in
                self?.panel?.orderOut(nil)
            }
        ))
        return p
    }
}
