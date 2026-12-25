import AppKit

// Only address the captured process and window. Never send a global mouse click.
struct WindowTarget {
    let id: CGWindowID
    let pid: pid_t

    // Read geometry and desktop visibility from a single WindowServer snapshot.
    // A closed window is different from a window on another Space.
    struct State {
        let frame: CGRect
        let onDesktop: Bool
    }
    var state: State? {
        guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String:Any]])?.first,
              info[kCGWindowOwnerPID as String] as? Int32 == pid,
              info[kCGWindowNumber as String] as? UInt32 == id,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        return State(frame: frame, onDesktop: info[kCGWindowIsOnscreen as String] as? Bool == true)
    }
    func frame() -> CGRect? { state?.frame }
    var onDesktop: Bool { state?.onDesktop == true }

    // macOS needs a window-local point for background events. Disable input if unavailable.
    typealias SetPoint = @convention(c) (CGEvent, CGPoint) -> Void
    static let setPoint: SetPoint? = {
        guard let fn = dlsym(dlopen(nil,RTLD_NOW),"CGEventSetWindowLocation") else {return nil}
        return unsafeBitCast(fn,to:SetPoint.self)
    }()

    func send(_ event: CGEvent, at point: CGPoint) {
        let kind: NSEvent.EventType
        switch event.type {
        case .leftMouseDown, .scrollWheel: kind = .leftMouseDown
        case .leftMouseUp: kind = .leftMouseUp
        case .leftMouseDragged: kind = .leftMouseDragged
        case .mouseMoved: kind = .mouseMoved
        default: return
        }
        let position = CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
        guard let f = frame(), f.contains(point), let setPoint = Self.setPoint,
              let base = NSEvent.mouseEvent(
                with: kind, location: position, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(id),
                context: nil, eventNumber: 1, clickCount: kind == .mouseMoved ? 0 : 1,
                pressure: kind == .leftMouseDown || kind == .leftMouseDragged ? 1 : 0
              )?.cgEvent else { return }
        let raw = event
        let event = base
        event.type = raw.type
        event.flags = []
        event.location = point
        if raw.type == .scrollWheel {
            for field in [CGEventField.scrollWheelEventDeltaAxis1,.scrollWheelEventDeltaAxis2,.scrollWheelEventPointDeltaAxis1,.scrollWheelEventPointDeltaAxis2,.scrollWheelEventIsContinuous,.scrollWheelEventScrollPhase,.scrollWheelEventMomentumPhase,.scrollWheelEventFixedPtDeltaAxis1,.scrollWheelEventFixedPtDeltaAxis2] {
                event.setIntegerValueField(field,value:raw.getIntegerValueField(field))
            }
        } else {event.setIntegerValueField(.mouseEventClickState,value:raw.getIntegerValueField(.mouseEventClickState))}
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value:Int64(id))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value:Int64(id))
        setPoint(event,CGPoint(x:point.x-f.minX,y:point.y-f.minY))
        event.postToPid(pid)
    }

    static func mapped(_ point: CGPoint, video: CGRect, window: CGRect) -> CGPoint? {
        guard video.contains(point), !window.isEmpty else { return nil }
        return CGPoint(x:window.minX + (point.x-video.minX)/video.width*window.width,
                       y:window.minY + (video.maxY-point.y)/video.height*window.height)
    }

    func pointer(_ type: CGEventType, at point: CGPoint, count: Int) {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: .left) else { return }
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        send(event, at: point)
    }

    func click(at point: CGPoint, count: Int) {
        pointer(.leftMouseDown, at: point, count: count)
        pointer(.leftMouseUp, at: point, count: count)
    }
}

struct Stretch {
    let start: CGRect
    let mouse: CGPoint
    let x: CGFloat
    let y: CGFloat

    init?(_ frame:CGRect, _ point:CGPoint) {
        start = frame
        mouse = point
        let dx = min(point.x-frame.minX,frame.maxX-point.x)
        let dy = min(point.y-frame.minY,frame.maxY-point.y)
        let corner = dx < 21 && dy < 21
        x = dx < 7 || corner ? (point.x < frame.midX ? -1 : 1) : 0
        y = dy < 7 || corner ? (point.y < frame.midY ? -1 : 1) : 0
        if x == 0 && y == 0 { return nil }
    }

    func resized(_ p:CGPoint, minWidth:CGFloat, screen:CGRect) -> CGRect {
        let ratio = start.width/start.height
        let dx = x*(p.x-mouse.x)
        let dy = y*(p.y-mouse.y)
        let delta = (dx + dy/ratio)/(x*x + y*y/(ratio*ratio))
        let horizontal = x > 0 ? screen.maxX-start.minX : x < 0 ? start.maxX-screen.minX :
            2*min(start.midX-screen.minX,screen.maxX-start.midX)
        let vertical = y > 0 ? screen.maxY-start.minY : y < 0 ? start.maxY-screen.minY :
            2*min(start.midY-screen.minY,screen.maxY-start.midY)
        let w = max(minWidth,min(start.width+delta,horizontal,vertical*ratio)).rounded()
        let h = (w/ratio).rounded()
        return CGRect(x:start.minX+(start.width-w)*(1-x)/2,
                      y:start.minY+(start.height-h)*(1-y)/2,width:w,height:h)
    }
}

extension WindowTarget {
    // Never post keys to a process whose focused window differs from the one pinned.
    typealias WindowIDForElement = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    static let getID: WindowIDForElement? = {
        guard let symbol = dlsym(dlopen(nil,RTLD_NOW),"_AXUIElementGetWindow") else {return nil}
        return unsafeBitCast(symbol,to:WindowIDForElement.self)
    }()
    func focused() -> Bool {
        guard AXIsProcessTrusted(), let getID = Self.getID, frame() != nil else {return false}
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.15)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute as CFString,&result) == .success,
              let result, CFGetTypeID(result) == AXUIElementGetTypeID() else {return false}
        var current: CGWindowID = 0
        return getID(result as! AXUIElement,&current) == .success && current == id
    }
    func key(_ event:NSEvent) -> Bool {
        guard event.type == .keyDown || event.type == .keyUp, focused(),
              let key = CGEvent(keyboardEventSource:nil,virtualKey:event.keyCode,keyDown:event.type == .keyDown) else {return false}
        key.flags = CGEventFlags(rawValue:UInt64(event.modifierFlags.rawValue))
        if event.modifierFlags.intersection([.command,.control,.function]).isEmpty,
           let chars = event.characters, !chars.isEmpty {
            let units = Array(chars.utf16)
            key.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
        }
        key.setIntegerValueField(.keyboardEventAutorepeat,value:event.isARepeat ? 1 : 0)
        key.postToPid(pid)
        return true
    }
}

extension WindowTarget {
    // A window on a different Space can keep a valid ID and stale coordinates.
    // Raise only the original window. Never repeat a click after switching Spaces.
    @MainActor func reveal() {
        guard frame() != nil, let app = NSRunningApplication(processIdentifier:pid) else {return}
        let root = AXUIElementCreateApplication(pid)
        var windows: CFTypeRef?
        AXUIElementSetMessagingTimeout(root,0.25)
        AXUIElementCopyAttributeValue(root,kAXWindowsAttribute as CFString,&windows)
        var candidates = windows as? [AXUIElement] ?? []
        var current: CFTypeRef?
        if AXUIElementCopyAttributeValue(root,kAXFocusedWindowAttribute as CFString,&current) == .success,
           let current, CFGetTypeID(current) == AXUIElementGetTypeID() {
            candidates.append(current as! AXUIElement)
        }
        let window = candidates.first { candidate in
            var number:CGWindowID = 0
            return Self.getID?(candidate,&number) == .success && number == id
        }
        if app.isHidden {app.unhide()}
        if let window {
            AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
            AXUIElementPerformAction(window,kAXRaiseAction as CFString)
        }
        app.activate(options:[])
    }
}
