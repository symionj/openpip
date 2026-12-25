import AppKit

@MainActor
final class WindowStage {
    let target: WindowTarget
    private let element: AXUIElement
    private let original: CGRect
    private let fullscreen: Bool
    private var display: PinlightDisplay?
    private var normalFrame: CGRect?
    private var restoring = false
    private var changed = false

    private static func read<T>(_ element:AXUIElement,_ key:String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success else {return nil}
        return value as? T
    }
    init?(_ target:WindowTarget) {
        guard AXIsProcessTrusted(), let getID = WindowTarget.getID, let frame = target.frame() else {return nil}
        let root = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(root,0.5)
        var windows: [AXUIElement] = Self.read(root,kAXWindowsAttribute) ?? []
        if let current:AXUIElement = Self.read(root,kAXFocusedWindowAttribute) {windows.append(current)}
        guard let element = windows.first(where:{ item in
            var number:CGWindowID = 0
            return getID(item,&number) == .success && number == target.id
        }) else {return nil}
        var canMove:DarwinBoolean = false
        AXUIElementIsAttributeSettable(element,kAXPositionAttribute as CFString,&canMove)
        self.fullscreen = Self.read(element,"AXFullScreen") ?? false
        guard canMove.boolValue || fullscreen else {return nil}
        self.target = target
        self.element = element
        self.original = frame
        AXUIElementSetMessagingTimeout(element,0.6)
    }

    private func place(_ rect:CGRect) {
        var origin = rect.origin
        var size = rect.size
        guard let p = AXValueCreate(.cgPoint,&origin), let s = AXValueCreate(.cgSize,&size) else {return}
        AXUIElementSetAttributeValue(element,kAXPositionAttribute as CFString,p)
        AXUIElementSetAttributeValue(element,kAXSizeAttribute as CFString,s)
        AXUIElementSetAttributeValue(element,kAXPositionAttribute as CFString,p)
    }
    private func wait(_ ms:Int) async {try? await Task.sleep(for:.milliseconds(ms))}

    func start() async -> Bool {
        guard NSScreen.screens.count == 1, NSScreen.screensHaveSeparateSpaces,
              let mainMode = CGDisplayCopyDisplayMode(CGMainDisplayID()),
              original.width <= 4096, original.height <= 4096 else {return false}
        let primary = CGMainDisplayID()
        let physical = CGDisplayBounds(primary)
        if fullscreen {
            guard AXUIElementSetAttributeValue(element,"AXFullScreen" as CFString,kCFBooleanFalse) == .success else {return false}
            changed = true
            await wait(950)
            for _ in 0..<10 {
                if Self.read(element,"AXFullScreen") == false && target.onDesktop {break}
                await wait(160)
            }
            guard !restoring, Self.read(element,"AXFullScreen") == false, target.onDesktop else {return false}
        }
        guard !restoring, let current = target.frame() else {return false}
        normalFrame = current
        let width = max(1280,Int(ceil((original.width+64)/16))*16)
        let height = max(900,Int(ceil((original.height+144)/16))*16)
        display = PinlightDisplay(width:UInt(width),height:UInt(height))
        guard let id=display?.identifier else {return false}
        await wait(850)
        guard !restoring, CGDisplayIsOnline(id) != 0, CGDisplayIsInMirrorSet(id)==0, primary == CGMainDisplayID() else {return false}
        var config:CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else {return false}
        guard CGConfigureDisplayWithDisplayMode(config,primary,mainMode,nil) == .success,
              CGConfigureDisplayOrigin(config,id,Int32(physical.maxX),Int32(physical.maxY)-1) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        guard CGCompleteDisplayConfiguration(config,.forSession) == .success else {return false}
        await wait(550)
        let bounds = CGDisplayBounds(id)
        guard !restoring, CGDisplayBounds(primary)==physical, !physical.intersects(bounds), !bounds.isEmpty else {return false}
        let destination = CGRect(origin:CGPoint(x:bounds.minX+20,y:bounds.minY+52),size:original.size)
        changed = true
        place(destination)
        await wait(450)
        guard !restoring, let frame = target.frame(), bounds.contains(frame), target.onDesktop,
              abs(frame.width-original.width)<3,abs(frame.height-original.height)<3 else {return false}
        return true
    }

    func restore() async {
        guard !restoring else {return}
        restoring = true
        if changed, let normalFrame {place(normalFrame);await wait(180)}
        let hadDisplay = display != nil
        display = nil
        if hadDisplay {await wait(800)}
        if changed, target.frame() != nil {
            if let normalFrame {place(normalFrame)}
            if fullscreen {
                AXUIElementSetAttributeValue(element,"AXFullScreen" as CFString,kCFBooleanTrue)
                await wait(950)
            }
        }
    }
}
