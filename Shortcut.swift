import AppKit
import Carbon

/// Own only this key combination, and only for the lifetime of the registration.
/// No keyboard monitor, event tap or changes to macOS keyboard preferences.
@MainActor
final class AreaShortcut {
    static let id = EventHotKeyID(signature: 0x504C4954, id: 4)
    static let minimizeID = EventHotKeyID(signature: id.signature, id: 13)
    private let identifier: EventHotKeyID
    private let keyCode: UInt32
    private let modifiers: UInt32

    init(minimize: Bool = false) {
        identifier = minimize ? Self.minimizeID : Self.id
        keyCode = UInt32(minimize ? kVK_ANSI_M : kVK_ANSI_4)
        modifiers = UInt32(minimize ? controlKey | optionKey : cmdKey | shiftKey)
    }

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
                let owner = Unmanaged<AreaShortcut>.fromOpaque(context).takeUnretainedValue()
                guard id.signature == owner.identifier.signature, id.id == owner.identifier.id else {
                    return OSStatus(eventNotHandledErr)
                }
                owner.action?()
                return noErr
            }
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return false }
        guard RegisterEventHotKey(keyCode, modifiers, identifier,
                                  GetApplicationEventTarget(), identifier.id == Self.id.id ? OptionBits(kEventHotKeyExclusive) : 0, &key) == noErr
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
