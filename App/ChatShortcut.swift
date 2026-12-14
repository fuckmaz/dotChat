import AppKit
import Carbon.HIToolbox

/// Each chord has its own registration so one conflict never disables the other.
@MainActor @Observable
final class ChatShortcut {
    static let shared = ChatShortcut(id: 1, key: kVK_ANSI_D)
    static let screenshot = ChatShortcut(id: 2, key: kVK_ANSI_S)
    static let preferenceKey = "enableGlobalShortcut"
    static let screenshotPreferenceKey = "enableScreenshotShortcut"
    private static let signature: OSType = 0x444F5443 // DOTC
    private let id: UInt32
    private let key: UInt32
    private var hotKey: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    private(set) var unavailable = false
    var toggle: (() -> Void)?

    private init(id: UInt32, key: Int) {
        self.id = id
        self.key = UInt32(key)
    }

    func register(_ enabled: Bool) {
        unavailable = false
        if !enabled {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil
            if Self.shared.hotKey == nil, Self.screenshot.hotKey == nil, let handler = Self.handler {
                RemoveEventHandler(handler)
                Self.handler = nil
            }
            return
        }
        guard hotKey == nil else { return }
        let target = GetApplicationEventTarget()
        let identifier = EventHotKeyID(signature: Self.signature, id: id)
        if !Self.installHandler() || RegisterEventHotKey(key, UInt32(controlKey | optionKey),
                                                        identifier, target, 0, &hotKey) != noErr {
            register(false)
            unavailable = true
        }
    }

    private static func installHandler() -> Bool {
        guard handler == nil else { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x444F5443, id.id == 1 || id.id == 2 else {
                return OSStatus(eventNotHandledErr)
            }
            let number = id.id
            Task { @MainActor in
                let shortcut = number == 1 ? ChatShortcut.shared : ChatShortcut.screenshot
                if shortcut.hotKey != nil { shortcut.toggle?() }
            }
            return noErr
        }, 1, &type, nil, &handler) == noErr
    }
}
