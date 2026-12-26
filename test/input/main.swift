import AppKit
import ScreenCaptureKit

func check(_ condition: Bool, _ label: String) {
    if !condition {
        print("FAIL", label)
        exit(1)
    }
    print("PASS", label)
}

func wait(_ duration: Double) async {
    try? await Task.sleep(for: .seconds(duration))
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    let pid = Int32(CommandLine.arguments[1])!
    func info() -> [String: Any]? {
        (CGWindowListCopyWindowInfo(.optionAll, 0) as? [[String: Any]])?.first {
            $0["kCGWindowOwnerPID"] as? Int32 == pid && $0["kCGWindowLayer"] as? Int == 0 &&
            ($0["kCGWindowName"] as? String)?.hasPrefix("Pinlight ") == true
        }
    }
    func title() -> String { info()?["kCGWindowName"] as? String ?? "Missing" }
    for _ in 0..<40 {
        if info() != nil { break }
        await wait(0.1)
    }
    guard let id = info()?["kCGWindowNumber"] as? UInt32 else {
        print("Missing isolated browser window")
        exit(1)
    }
    let target = WindowTarget(id: id, pid: pid)
    guard let browser = NSRunningApplication(processIdentifier: pid) else { exit(1) }
    if !target.onDesktop {
        _ = browser.activate(options: [])
        for _ in 0..<30 {
            if target.onDesktop { break }
            await wait(0.1)
        }
    }
    let f = target.frame()!
    let cover = NSWindow(contentRect: CGRect(x: f.minX, y: CGDisplayBounds(CGMainDisplayID()).height - f.maxY,
                                            width: f.width, height: f.height),
                         styleMask: [.titled], backing: .buffered, defer: false)
    cover.title = "Pinlight • Testing a covered text field"
    check(target.onDesktop && AXIsProcessTrusted(), "Visible test window and access")
    let selection = CGRect(x: f.width - 240, y: f.height - 360, width: 240, height: 360)
    let preview = Preview(screen: NSScreen.main!, selection: selection, onClose: {}, onReselect: {})
    preview.setCrop(Region.crop(selection, in: CGRect(origin: .zero, size: f.size)))
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let source = content.windows.first(where: { $0.windowID == id }) else { exit(2) }
    let pin = PinSession(panel: preview, target: target, name: "Text field",
                         filter: SCContentFilter(desktopIndependentWindow: source))
    try await pin.connect()
    preview.show()
    await wait(0.45)
    let panel = app.windows.first { $0.title == "Live Preview" }!
    let canvas = panel.contentView!
    let button = canvas.subviews.flatMap(\.subviews).first { $0.identifier?.rawValue == "interactionToggle" } as! NSButton
    @MainActor func pointer(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                           context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    @MainActor func typeKey(_ key: String, _ code: UInt16) {
        for down in [true, false] {
            let event = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                         context: nil, characters: key, charactersIgnoringModifiers: key,
                                         isARepeat: false, keyCode: code)!
            panel.sendEvent(event)
        }
    }
    @MainActor func wheel(_ point: CGPoint) {
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                            wheel1: 12, wheel2: 0, wheel3: 0)!
        let p = panel.convertPoint(toScreen: point)
        wheel.location = CGPoint(x: p.x, y: CGDisplayBounds(CGMainDisplayID()).height - p.y)
        canvas.scrollWheel(with: NSEvent(cgEvent: wheel)!)
    }
    @MainActor func verify(_ label: String, _ point: CGPoint) async {
        let x = selection.minX + point.x / canvas.bounds.width * selection.width
        let y = selection.maxY - point.y / canvas.bounds.height * selection.height
        for _ in 0..<15 {
            await wait(0.06)
            let parts = title().split(separator: " ")
            if parts.count == 4, parts[1] == label,
               abs((Double(parts[2]) ?? -100) - x) <= 2, abs((Double(parts[3]) ?? -100) - y) <= 2 {
                print("PASS", title())
                return
            }
        }
        print("FAIL expected", label, x, y, "received", title())
        exit(3)
    }
    if !browser.isActive {
        _ = browser.activate(options: [])
        await wait(0.35)
    }
    check(browser.isActive, "Test browser active for hover")
    check(button.state == .on && !panel.isKeyWindow, "Interaction starts on without stealing focus")
    button.performClick(nil)
    let offTitle = title()
    let start = CGPoint(x: 122, y: 120)
    canvas.mouseMoved(with: pointer(.mouseMoved, start))
    wheel(start)
    await wait(0.25)
    check(!panel.canBecomeKey && button.state == .off && title() == offTitle, "View-only ignores hover and wheel")
    button.performClick(nil)
    let selectedColor = canvas.layer?.borderColor
    check(panel.canBecomeKey && button.state == .on && canvas.layer?.borderWidth == 1.5,
          "Toggle on immediately highlights preview")
    check(browser.isActive, "Turning on interaction preserves app focus")
    canvas.mouseMoved(with: pointer(.mouseMoved, start))
    await verify("Hover", start)
    let large = CGSize(width: 380, height: 570)
    panel.setContentSize(large)
    await wait(0.25)
    let point = CGPoint(x: 291, y: 94)
    canvas.mouseMoved(with: pointer(.mouseMoved, point))
    await verify("Hover", point)
    let beforeControls = title()
    let toolbar = canvas.convert(button.bounds, from: button)
    canvas.mouseMoved(with: pointer(.mouseMoved, CGPoint(x: toolbar.midX, y: toolbar.midY)))
    canvas.mouseMoved(with: pointer(.mouseMoved, CGPoint(x: 3, y: 3)))
    await wait(0.2)
    check(title() == beforeControls, "Controls and grips do not forward")
    cover.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    await wait(0.45)
    wheel(point)
    await verify("Wheel", point)
    panel.sendEvent(pointer(.leftMouseDown, start))
    let drag = CGPoint(x: 205, y: 185)
    panel.sendEvent(pointer(.leftMouseDragged, drag))
    await verify("Drag", drag)
    panel.sendEvent(pointer(.leftMouseUp, drag))
    await wait(0.15)
    panel.sendEvent(pointer(.leftMouseDown, point))
    panel.sendEvent(pointer(.leftMouseUp, point))
    await verify("Click", point)
    check(panel.isKeyWindow && panel.firstResponder === canvas && target.focused(), "Keyboard focused on clicked window")
    check(canvas.layer?.borderWidth == 2.5, "Focused border is stronger")
    await wait(3.6)
    check(button.state == .on && panel.isKeyWindow && canvas.layer?.borderColor == selectedColor,
          "Idle field keeps focus and outline")
    typeKey("a", 0)
    await wait(0.3)
    check(title() == "Pinlight Typed a", "Typing reaches the test field")
    button.performClick(nil)
    check(!panel.canBecomeKey && !panel.isKeyWindow && button.state == .off &&
          canvas.layer?.borderColor != selectedColor, "Toggle off releases keyboard and clears outline")
    canvas.mouseMoved(with: pointer(.mouseMoved, start))
    wheel(start)
    typeKey("b", 11)
    await wait(0.25)
    check(title() == "Pinlight Typed a", "Typing, hover and wheel stay off")
    button.performClick(nil)
    panel.sendEvent(pointer(.leftMouseDown, start))
    panel.sendEvent(pointer(.leftMouseUp, start))
    await verify("Click", start)
    typeKey("\u{1b}", 53)
    await wait(0.15)
    check(!panel.isKeyWindow && button.state == .on && canvas.layer?.borderColor == selectedColor &&
          canvas.layer?.borderWidth == 1.5, "Escape releases typing but keeps the selected outline")
    let beforeEscape = title()
    typeKey("b", 11)
    await wait(0.2)
    check(title() == beforeEscape, "Escape blocks subsequent typing")
    pin.close()
    exit(0)
}
app.run()
