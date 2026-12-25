import AppKit
import Carbon

/// Own only this key combination, and only for the lifetime of the registration.
/// No keyboard monitor, event tap or changes to macOS keyboard preferences.
@MainActor
final class AreaShortcut {
    static let id = EventHotKeyID(signature: 0x504C4954, id: 4)
    private var handler: EventHandlerRef?
    private var key: EventHotKeyRef?
    private var action: (() -> Void)?
    var registered: Bool { key != nil }
    isolated deinit { stop() }

    @discardableResult
    func start(_ action: @escaping () -> Void) -> Bool {
        stop()
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                  eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else {
                return OSStatus(eventNotHandledErr)
            }
            return MainActor.assumeIsolated {
                guard id.signature == AreaShortcut.id.signature, id.id == AreaShortcut.id.id else {
                    return OSStatus(eventNotHandledErr)
                }
                let owner = Unmanaged<AreaShortcut>.fromOpaque(context).takeUnretainedValue()
                owner.action?()
                return noErr
            }
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return false }
        guard RegisterEventHotKey(UInt32(kVK_ANSI_4), UInt32(cmdKey | shiftKey), Self.id,
                                  GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key) == noErr
        else { stop(); return false }
        self.action = action
        return true
    }

    func stop() {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        key = nil
        handler = nil
        action = nil
    }
}
