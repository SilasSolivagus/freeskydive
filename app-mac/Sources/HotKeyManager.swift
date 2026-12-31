import Carbon
import Foundation

@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()

    var onToggleMic: (() -> Void)?
    var onTogglePrompt: (() -> Void)?

    private var eventHandler: EventHandlerRef?
    private var refs: [EventHotKeyRef] = []

    func register() {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return noErr }
                let id = hotKeyID.id
                Task { @MainActor in
                    if id == 1 { HotKeyManager.shared.onToggleMic?() }
                    else if id == 2 { HotKeyManager.shared.onTogglePrompt?() }
                }
                return noErr
            },
            1,
            &spec,
            nil,
            &eventHandler
        )

        let sig = OSType(0x46534B44) // 'FSKD'
        let bindings: [(UInt32, UInt32, UInt32)] = [
            (1, UInt32(kVK_Space), UInt32(optionKey)),
            (2, UInt32(kVK_Space), UInt32(controlKey | optionKey))
        ]
        for (id, code, mods) in bindings {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: sig, id: id)
            if RegisterEventHotKey(code, mods, hkID, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
            }
        }
    }

    func unregister() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        if let handler = eventHandler { RemoveEventHandler(handler) }
        eventHandler = nil
    }
}
