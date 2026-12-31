import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var engine = EngineBridge()
    private var config = ConfigStore.load()
    private var capsule: FloatingCapsuleController!
    private var promptPanel: PromptPanelController!
    private var settingsWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        capsule = FloatingCapsuleController(engine: engine, config: config)
        promptPanel = PromptPanelController { [weak self] text in
            self?.engine.injectText(text)
        }

        HotKeyManager.shared.onToggleMic = { [weak self] in self?.engine.toggleMic() }
        HotKeyManager.shared.onTogglePrompt = { [weak self] in self?.promptPanel.toggle() }
        HotKeyManager.shared.register()

        engine.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshMenuBar() }
            }
            .store(in: &cancellables)

        refreshMenuBar()
        capsule.show()
        engine.start(with: config)
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyManager.shared.unregister()
        capsule.saveOrigin(into: &config)
        ConfigStore.save(config)
        engine.stop()
    }

    private func refreshMenuBar() {
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: engine.statusSymbolName, accessibilityDescription: "FreeSkydive")
            button.toolTip = "FreeSkydive · \(engine.stateLabel)"
        }
        let menu = NSMenu()
        let status = NSMenuItem(title: "状态：\(engine.stateLabel)", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let micItem = NSMenuItem(title: engine.micMuted ? "开麦" : "静音", action: #selector(toggleMic), keyEquivalent: "")
        micItem.target = self
        menu.addItem(micItem)

        let modeItem = NSMenuItem(title: engine.mode == "show" ? "切回动手模式" : "切换仅标注模式", action: #selector(toggleMode), keyEquivalent: "")
        modeItem.target = self
        menu.addItem(modeItem)

        let promptItem = NSMenuItem(title: "文字插话", action: #selector(openPrompt), keyEquivalent: "")
        promptItem.target = self
        menu.addItem(promptItem)

        let capsuleItem = NSMenuItem(title: capsule.isVisible ? "隐藏悬浮条" : "显示悬浮条", action: #selector(toggleCapsule), keyEquivalent: "")
        capsuleItem.target = self
        menu.addItem(capsuleItem)

        let clearItem = NSMenuItem(title: "清除标注", action: #selector(clearAnnotations), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)

        if engine.isBusy {
            let stopItem = NSMenuItem(title: "急停", action: #selector(emergencyStop), keyEquivalent: "")
            stopItem.target = self
            menu.addItem(stopItem)
        }

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "模型与权限设置", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    @objc private func toggleMic() { engine.toggleMic() }
    @objc private func toggleMode() { engine.setMode(engine.mode == "show" ? "do" : "show") }
    @objc private func openPrompt() { promptPanel.toggle() }
    @objc private func toggleCapsule() { capsule.toggle(); refreshMenuBar() }
    @objc private func clearAnnotations() { engine.clearAnnotations() }
    @objc private func emergencyStop() { engine.emergencyStop() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    @objc private func openSettings() {
        if let win = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(config: config) { [weak self] updated in
            guard let self else { return }
            self.config = updated
            ConfigStore.save(updated)
            self.engine.start(with: updated)
            self.settingsWindow?.close()
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "FreeSkydive 设置"
        win.contentView = NSHostingView(rootView: view)
        win.center()
        win.isReleasedWhenClosed = false
        self.settingsWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

@main
struct FreeSkydiveEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
