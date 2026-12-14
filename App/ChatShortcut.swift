import AppKit
import Carbon.HIToolbox

/// Register only the chosen chord. No keyboard event monitor or Accessibility access.
@MainActor @Observable
final class ChatShortcut {
    static let shared = ChatShortcut()
    static let preferenceKey = "enableGlobalShortcut"
    private static let signature: OSType = 0x444F5443 // DOTC
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var unavailable = false
    var toggle: (() -> Void)?

    func register(_ enabled: Bool) {
        unavailable = false
        if !enabled {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            return
        }
        guard hotKey == nil else { return }
        let target = GetApplicationEventTarget()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(target, { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x444F5443, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            Task { @MainActor in ChatShortcut.shared.toggle?() }
            return noErr
        }, 1, &type, nil, &handler)
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        if status != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(controlKey | optionKey),
                                                id, target, 0, &hotKey) != noErr {
            register(false)
            unavailable = true
        }
    }
}
