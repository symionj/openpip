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
                let owner = Unmanaged<AreaShortcut>.fromOpaque(context).takeUnretainedValue()
                guard id.signature == AreaShortcut.id.signature, id.id == AreaShortcut.id.id else {
                    return OSStatus(eventNotHandledErr)
                }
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

/// A modifier-only tap completes on release. Extra modifiers, clicks or
/// ordinary keys cancel the gesture, including shortcuts used in other apps.
struct ModifierTap {
    private var start: (time: TimeInterval, count: UInt32)?
    private var paired = false
    private var cancelled = false

    mutating func update(_ flags: NSEvent.ModifierFlags, at time: TimeInterval, count: UInt32) -> Bool {
        let keys = flags.intersection([.control, .option, .command, .shift, .function])
        if keys.isEmpty {
            defer { self = ModifierTap() }
            guard let start, paired, !cancelled, count == start.count else { return false }
            return (0...0.5).contains(time - start.time)
        }
        if start == nil { start = (time, count) }
        if !keys.isSubset(of: [.control, .option]) { cancelled = true }
        if keys == [.control, .option] {
            if paired { cancelled = true }
            paired = true
        }
        return false
    }
}

@MainActor
final class ModifierShortcut {
    private var local: Any?
    private var global: Any?
    private var tap = ModifierTap()
    var registered: Bool { local != nil && global != nil }
    var available: Bool { registered && AXIsProcessTrusted() && !NSWorkspace.shared.isVoiceOverEnabled }
    isolated deinit { stop() }

    func start(_ action: @escaping () -> Void) {
        stop()
        // Observe only modifier transitions. Event counts let us reject other
        // shortcuts without reading the keys typed or intercepting input.
        let observe: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            let count = types.reduce(UInt32(0)) {
                $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
            }
            if self.tap.update(event.modifierFlags, at: event.timestamp, count: count),
               self.available, NSEvent.pressedMouseButtons == 0 { action() }
        }
        global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: observe)
        local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            observe(event)
            return event
        }
    }

    func stop() {
        if let local { NSEvent.removeMonitor(local) }
        if let global { NSEvent.removeMonitor(global) }
        local = nil
        global = nil
        tap = ModifierTap()
    }
}
