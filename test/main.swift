import AppKit
import ScreenCaptureKit
import AVFoundation
import Carbon

final class PressReceiver: NSView {
    var downs: [CGPoint] = []
    var ups: [CGPoint] = []
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { downs.append(event.locationInWindow) }
    override func mouseUp(with event: NSEvent) { ups.append(event.locationInWindow) }
}

func check(_ success: Bool, _ message: String) {
    guard success else {
        print("FAIL", message)
        exit(1)
    }
}

func near(_ lhs: CGPoint, _ rhs: CGPoint, tolerance: CGFloat = 1) -> Bool {
    abs(lhs.x - rhs.x) < tolerance && abs(lhs.y - rhs.y) < tolerance
}

// Send the Carbon message only to this process. Never send a global keystroke.
@MainActor
func checkShortcut() {
    let shortcut = AreaShortcut()
    let picker = Picker()
    defer { shortcut.stop(); picker.cancel() }
    var count = 0
    let registered = shortcut.start {
        count += 1
        picker.start { _, _ in }
    }
    check(registered && shortcut.registered, "Register ⌘⇧4 (quit any other copy with this shortcut enabled)")
    let conflict = AreaShortcut()
    check(!conflict.start { count += 10 } && !conflict.registered, "Conflicting shortcut stays off")
    var event: EventRef?
    check(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), GetCurrentEventTime(),
                      0, &event) == noErr, "Create shortcut event")
    guard let event else { exit(1) }
    defer { ReleaseEvent(event) }
    func send(_ signature: OSType, _ key: UInt32) {
        var identifier = EventHotKeyID(signature: signature, id: key)
        check(SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                MemoryLayout<EventHotKeyID>.size, &identifier) == noErr, "Set shortcut ID")
        _ = SendEventToEventTarget(event, GetApplicationEventTarget())
    }
    let id = AreaShortcut.id
    send(id.signature, 5)
    send(0, id.id)
    check(count == 0 && !picker.isActive, "Ignore unrelated shortcuts")
    send(id.signature, id.id)
    check(count == 1 && picker.isActive, "Shortcut opens picker exactly once")
    picker.cancel()
    shortcut.stop()
    send(id.signature, id.id)
    check(!shortcut.registered && !picker.isActive && count == 1, "Shortcut off removes handler")
    check(shortcut.start { count += 1 }, "Release and re-register shortcut")
    send(id.signature, id.id)
    check(count == 2 && !picker.isActive, "Only current action runs")
    print("PASS ⌘⇧4 registration, conflict, picker, unrelated events, off and on")
}

@MainActor
func checkZoom(_ window: NSWindow, screen: NSScreen) async throws {
    let original = window.frame
    let handle = window.contentView!.subviews.flatMap(\.subviews).first { $0.toolTip?.contains("Double-click to zoom") == true }!
    let edge = CGRect(origin: screen.visibleFrame.origin, size: original.size)
    for location in [original, edge] {
        window.setFrame(location, display: true)
        let before = window.frame
        for i in 0..<2 {
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
            handle.mouseDown(with: event)
            try await Task.sleep(for: .milliseconds(360))
            if i == 0 { check(window.frame.width > before.width, "Zoom in") }
        }
        check(window.frame == before, "Restore frame \(before), got \(window.frame)")
    }
    window.setFrame(original, display: true)
    print("PASS zoom restores size and position, including at screen edges")
    let canvas = window.contentView!
    let point = handle.convert(CGPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
    let delta: CGFloat = original.midX > screen.visibleFrame.midX ? -22 : 22
    func event(_ type: NSEvent.EventType, _ dx: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x + dx, y: point.y),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    handle.mouseDown(with: event(.leftMouseDown, 0))
    handle.mouseDragged(with: event(.leftMouseDragged, delta))
    try await Task.sleep(for: .milliseconds(270))
    let layer = canvas.layer!
    let t = layer.presentation()!.transform
    let x = point.x - canvas.bounds.width * layer.anchorPoint.x
    let y = point.y - canvas.bounds.height * layer.anchorPoint.y
    check(abs(x * t.m11 + t.m41 - x) < 0.1 && abs(y * t.m22 + t.m42 - y) < 0.1,
          "Dotted handle stays under the pointer")
    check(abs(window.frame.minX - original.minX - delta) < 1, "Handle moves the pin")
    handle.mouseUp(with: event(.leftMouseUp, 0))
    try await Task.sleep(for: .milliseconds(260))
    check(layer.presentation()!.opacity == 1 && CATransform3DIsIdentity(layer.presentation()!.transform),
          "Handle release restores appearance")
    window.setFrame(original, display: true)
    print("PASS off-center handle drag stays anchored and settles")
}

@MainActor
func checkKeepLive() {
    let suite = "openpip.PreferenceTest." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let prefs = LivePreferences(defaults: defaults)
    check(prefs.enabled, "Keep Live defaults to on")
    prefs.enabled = false
    let reopened = LivePreferences(defaults: UserDefaults(suiteName: suite)!)
    check(!reopened.enabled, "Keep Live stays off after reopening")
    reopened.enabled = true
    check(prefs.enabled, "Keep Live can be re-enabled")
    for item in LiveApp.choices() {
        check(item.configuration(restore: false, keepLive: false).arguments.isEmpty, "Normal launch")
        let live = item.configuration(restore: true, keepLive: true).arguments
        check(live.contains("--disable-backgrounding-occluded-windows"), "Background drawing requested")
        check(live.contains("--restore-last-session") == item.browser, "Browser restore only")
        print("PASS launch options", item.name)
    }
    print("PASS optional Keep Live settings")
}

func checkLayout() {
    let original = CGRect(x: 200, y: 200, width: 300, height: 150)
    for a in [0.0, 0.5, 1.0] {
        for b in [0.0, 0.5, 1.0] where a != 0.5 || b != 0.5 {
            let mouse = CGPoint(x: 200 + 300*a, y: 200 + 150*b)
            let resized = Stretch(original, mouse)!.resized(
                CGPoint(x: mouse.x + 200*(a-0.5), y: mouse.y + 100*(b-0.5)), minWidth: 100,
                screen: CGRect(x: 0, y: 0, width: 800, height: 600))
            check(resized.width == 400 && resized.height == 200, "Resize from edge or corner")
        }
    }
    let size = CGSize(width: 300, height: 480)
    let crop = CGRect(x: 0.75, y: 0.4, width: 0.25, height: 0.6)
    // A right-aligned selection after switching the source to a smaller window.
    // Include top/left padding, different display origins and rounded view sizes.
    for origin in [CGPoint.zero, CGPoint(x: -1300, y: 189), CGPoint(x: 70, y: -1000)] {
        let window = CGRect(origin: origin, size: CGSize(width: 900, height: 640))
        for width: CGFloat in [178, 281, 422, 620] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: (width * 1.6).rounded())
            let content = CGRect(x: 0.04, y: 0.02, width: 0.75, height: 0.8)
            let frame = CapturedWindow(content: content, size: window.size)
            let layout = PreviewLayout(bounds: bounds, selection: size, crop: crop, capture: frame)
            let image = layout.video.offsetBy(dx: layout.viewport.minX, dy: layout.viewport.minY)
            let actual = CGRect(x: image.minX + content.minX * image.width,
                                y: image.maxY - content.maxY * image.height,
                                width: content.width * image.width, height: content.height * image.height)
            check(near(actual.origin, layout.window.origin), "Image and input origins")
            check(abs(actual.width - layout.window.width) < 0.01 &&
                  abs(actual.height - layout.window.height) < 0.01, "Image and input sizes")
            for u in [0.04, 0.35, 0.95] { for v in [0.03, 0.6, 0.97] {
                let point = CGPoint(x: layout.viewport.minX + u * layout.viewport.width,
                                    y: layout.viewport.maxY - v * layout.viewport.height)
                let expected = CGPoint(x: window.maxX - (1 - u) * size.width,
                                       y: window.maxY - (1 - v) * size.height)
                let result = WindowTarget.mapped(point, video: layout.window, window: window)
                check(result.map { near($0, expected, tolerance: 0.01) } == true, "Pointer registration")
            }}
        }
    }
    print("PASS 8 resize handles and 108 crop positions")
}

func checkActivity() {
    var health = CaptureHealth()
    health.update(.idle, at: 1)
    check(!health.usable(at: 1), "Idle before first picture is unsafe")
    health.update(.complete, at: 2)
    health.update(.idle, at: 6)
    health.snapshot(at: 9)
    check(health.usable(at: 12), "Idle verified window stays interactive")
    check(!health.usable(at: 17), "Lost feed blocks input")
    for status in [SCFrameStatus.suspended, .blank, .stopped] {
        health.update(.complete, at: 18)
        health.update(status, at: 19)
        health.update(.idle, at: 20)
        health.snapshot(at: 21)
        check(!health.usable(at: 21), "Blocked stream cannot be unlocked by stale frames")
    }
    health.update(.complete, at: 22)
    check(health.usable(at: 22), "First usable frame restores input")
    for format in [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                   kCVPixelFormatType_420YpCbCr8BiPlanarFullRange] {
        var storage: CVPixelBuffer?
        check(CVPixelBufferCreate(nil, 128, 72, format, nil, &storage) == kCVReturnSuccess, "Allocate test image")
        let image = storage!
        let planar = CVPixelBufferIsPlanar(image)
        func fill(left: Bool, value: UInt8) {
            CVPixelBufferLockBaseAddress(image, [])
            defer { CVPixelBufferUnlockBaseAddress(image, []) }
            let bytes = planar ? 64 : 256
            let base = planar ? CVPixelBufferGetBaseAddressOfPlane(image, 0)! : CVPixelBufferGetBaseAddress(image)!
            let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(image, 0) : CVPixelBufferGetBytesPerRow(image)
            for y in 0..<72 { memset(base.advanced(by: y*stride + (left ? 0 : bytes)), Int32(value), bytes) }
            if planar {
                memset(CVPixelBufferGetBaseAddressOfPlane(image, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(image, 1) * 36)
            }
        }
        func sample() -> UInt64? {
            PictureActivity.sample(image, video: CGRect(x: -64, y: 0, width: 128, height: 72),
                                   viewport: CGSize(width: 64, height: 72))
        }
        fill(left: true, value: 12)
        fill(left: false, value: 37)
        let start = sample()
        fill(left: true, value: 209)
        check(start != nil && start == sample(), "Ignore movement outside selection")
        fill(left: false, value: 123)
        check(start != sample(), "Detect movement inside selection")
    }
    var watch = ChangeWatch()
    let still = [UInt32](repeating: 0, count: 36 * 64)
    let changed = [UInt32](repeating: 255, count: still.count)
    var noise = still
    noise[10] = 255
    for picture in [still, noise, changed, still, nil, nil, nil] {
        check(!watch.check(picture), "Ignore small noise and flashes")
    }
    check(!watch.check(changed) && !watch.check(nil) && !watch.check(nil), "Wait until still")
    check(watch.check(nil) && !watch.check(nil), "Notify once after a lasting change")
    for i in 0..<31 {
        check(!watch.check(i.isMultiple(of: 2) ? still : changed), "Ignore video")
    }
    for _ in 0..<5 { check(!watch.check(nil), "Ignore paused video") }
    check(!watch.check(changed) && !watch.check(nil) && !watch.check(nil) && watch.check(nil),
          "Resume watching after motion")
    print("PASS watch noise, flash, lasting change, motion and recovery")
    print("PASS capture health and crop isolation in three pixel formats")
}

@MainActor
func checkBubbles(_ screen: NSScreen) async {
    let box = CGRect(x: 80, y: 80, width: 320, height: 220)
    let a = Preview(screen: screen, selection: box, onClose: {}, onReselect: {})
    let b = Preview(screen: screen, selection: box, avoiding: [a.frame], onClose: {}, onReselect: {})
    a.otherBubbles = { [weak b] in b?.isBubble == true ? [b!.frame] : [] }
    b.otherBubbles = { [weak a] in a?.isBubble == true ? [a!.frame] : [] }
    let originals = [a.frame, b.frame]
    a.show()
    let source = NSApp.windows.first { $0.title == "Live Preview" && $0.isVisible }!
    try? await Task.sleep(for: .milliseconds(180))
    let controls = source.contentView?.subviews.flatMap(\.subviews)
    let minus = controls?.first { $0.toolTip == "Minimize to bubble" } as? NSButton
    minus?.performClick(nil)
    check(a.isBubble, "Minus minimizes one pin")
    let firstBubble = NSApp.windows.first { $0.title == "Minimized Pin" && $0.frame == a.frame }!
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        check(firstBubble.contentView?.layer?.animation(forKey: "bubblePop") != nil, "Bubble pops")
        check(source.ignoresMouseEvents, "Collapsing preview cannot forward clicks")
    }
    try? await Task.sleep(for: .milliseconds(570))
    check(!source.isVisible && firstBubble.isVisible, "Collapse finishes with just the bubble")
    b.show()
    func gesture(_ keys: [NSEvent.ModifierFlags], duration: Double = 0.25, extra: UInt32 = 0) -> Bool {
        var tap = ModifierTap()
        for flags in keys {
            check(!tap.update(flags, at: 1, count: 0), "Wait for full release")
        }
        return tap.update([], at: 1 + duration, count: extra)
    }
    let pair: NSEvent.ModifierFlags = [.control, .option]
    check(gesture([.option, pair, .control]), "Option first")
    check(!gesture([.control]) && !gesture([.option]), "Single modifier ignored")
    check(!gesture([.control, pair, .option], extra: 1), "Another key or click cancels")
    check(!gesture([.control, pair, .option], duration: 0.75), "Long holds ignored")
    check(!gesture([.control, pair, [.control,.option,.shift], pair]), "Extra modifier cancels")
    func toggle() {
        if gesture([.control, pair, .option]) { Preview.toggleAll([a,b]) }
    }
    toggle()
    check(a.isBubble && b.isBubble && !a.frame.intersects(b.frame), "Stack minimized pins")
    let window = NSApp.windows.first { $0.title == "Minimized Pin" && $0.frame == a.frame }!
    let icon = window.contentView!.subviews.first!
    let dot = window.contentView!.subviews.last!
    func change(_ pin: Preview) {
        pin.observe([UInt32](repeating: 0, count: 64))
        pin.observe([UInt32](repeating: 255, count: 64))
        for _ in 0..<3 { pin.observe(nil) }
    }
    check(dot.isHidden, "Start with no dot")
    check(dot.frame.size == CGSize(width: 18, height: 18) &&
          dot.layer?.backgroundColor == NSColor.systemBlue.cgColor &&
          dot.layer?.borderColor == NSColor.white.cgColor, "Larger blue dot with white outline")
    change(a)
    check(a.hasChange && !dot.isHidden && !b.hasChange, "Show dot only on changed bubble")
    b.watching = false
    change(b)
    check(!b.hasChange, "Disabled watch stays quiet")
    a.hide()
    check(!window.isVisible, "Hide bubble while selecting")
    a.show()
    check(window.isVisible, "Show bubble after selecting")
    func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: point), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    let end = screen.visibleFrame.insetBy(dx: 100, dy: 100).origin
    icon.mouseDown(with: mouse(.leftMouseDown, a.frame.origin))
    icon.mouseDragged(with: mouse(.leftMouseDragged, end))
    icon.mouseUp(with: mouse(.leftMouseUp, end))
    check(near(a.frame.origin, screen.visibleFrame.insetBy(dx: 14, dy: 14).origin), "Snap bottom left")
    icon.mouseDown(with: mouse(.leftMouseDown, a.frame.origin))
    icon.mouseUp(with: mouse(.leftMouseUp, a.frame.origin))
    check(!a.hasChange && dot.isHidden, "Click clears bubble dot")
    check(!a.isBubble && b.isBubble && a.frame == originals[0], "Click restores only one pin")
    toggle()
    toggle()
    try? await Task.sleep(for: .milliseconds(300))
    check(!a.isBubble && !b.isBubble && [a.frame, b.frame] == originals && source.isVisible &&
          !source.ignoresMouseEvents, "Rapid restore cancels the collapse")
    a.watching = false
    a.watching = true
    change(a)
    let canvas = NSApp.windows.first { $0.title == "Live Preview" && $0.frame == a.frame && $0.isVisible }!.contentView!
    let mark = canvas.subviews.last!
    check(!mark.isHidden && mark.frame.maxX == canvas.bounds.maxX - 8 &&
          mark.frame.maxY == canvas.bounds.maxY - 8, "Visible top-right dot")
    a.watching = false
    check(mark.isHidden, "Turning off clears the dot")
    toggle()
    a.dismiss()
    b.dismiss()
    check(!NSApp.windows.contains { $0.title == "Minimized Pin" && $0.isVisible }, "No orphan bubbles")
    print("PASS minimize button, shortcut, stacking, drag, click, restore, cleanup")
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        checkKeepLive()
        checkLayout()
        checkActivity()
        if !CommandLine.arguments.contains("--skip-shortcut") { checkShortcut() }
        guard let s = NSScreen.main else { exit(1) }
        if CommandLine.arguments.contains("--bubbles") { await checkBubbles(s); exit(0) }
        let picker = Picker()
        var canceled = false
        picker.start { screen, _ in canceled = screen == nil }
        picker.cancel()
        check(canceled, "Picker cancel")

        let win = NSWindow(contentRect: CGRect(x: 120, y: 160, width: 520, height: 320),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.backgroundColor = .black
        let corner = PressReceiver(frame: CGRect(x: 360, y: 0, width: 160, height: 240))
        corner.autoresizingMask = [.minXMargin, .maxYMargin]
        corner.wantsLayer = true
        corner.layer?.backgroundColor = NSColor.red.cgColor
        win.contentView!.addSubview(corner)
        win.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(280))
        let box = win.convertToScreen(corner.frame)
        let local = Region.topLeft(box, in: win.frame)
        check(local.origin == CGPoint(x: 360, y: 80), "Top-left coordinate conversion")
        let crop = Region.crop(local, in: CGRect(origin: .zero, size: win.frame.size))
        var reselected = false
        let panel = Preview(screen: s, selection: box, onClose: {}, onReselect: { reselected = true })
        panel.setCrop(crop)
        let sourceBefore = win.frame
        let screensBefore = NSScreen.screens.map { $0.frame }
        let pv = NSApp.windows.first { $0.title == "Live Preview" }!
        let frameBefore = pv.frame
        let canvas = pv.contentView!
        let toggle = canvas.subviews.flatMap(\.subviews).first {
            $0.identifier?.rawValue == "interactionToggle"
        } as! NSButton
        check(toggle.image != nil && toggle.state == .off && !pv.canBecomeKey, "No interaction before a source is assigned")
        do {
            let content = try await SCShareableContent.currentProcess
            let w = content.windows.first { Int($0.windowID) == win.windowNumber }!
            let session = PinSession(panel: panel, target: WindowTarget(id: w.windowID, pid: getpid()),
                                     name: "Test", filter: SCContentFilter(desktopIndependentWindow: w))
            try await session.connect()
            check(!pv.isVisible && session.feed?.receivingFrames == true, "Picture ready before reveal")
            print("PASS new pin has a picture before being shown")
            panel.show()
            try await Task.sleep(for: .milliseconds(500))
            check(pv.frame == frameBefore && win.frame == sourceBefore, "Stable preview and source")
            // Two independent previews of different regions of the same window.
            let otherBox = CGRect(origin: win.frame.origin, size: CGSize(width: 180, height: 120))
            let other = Preview(screen: s, selection: otherBox, avoiding: [panel.frame],
                                onClose: {}, onReselect: {})
            other.setCrop(Region.crop(Region.topLeft(otherBox, in: win.frame),
                                      in: CGRect(origin: .zero, size: win.frame.size)))
            let peer = PinSession(panel: other, target: session.target, name: "Other",
                                  filter: SCContentFilter(desktopIndependentWindow: w))
            let firstFeed = session.feed
            try await peer.connect()
            other.show()
            try await Task.sleep(for: .milliseconds(250))
            check(peer.id != session.id && peer.feed !== firstFeed && other.video.isReadyForDisplay &&
                  panel.video.isReadyForDisplay && pv.isVisible, "Two independent previews")
            check(!other.frame.intersects(panel.frame), "New pin avoids the first pin")
            other.hide()
            panel.hide()
            panel.show()
            other.show()
            peer.close()
            try await Task.sleep(for: .milliseconds(250))
            check(pv.isVisible && panel.frame == frameBefore && peer.feed == nil &&
                  session.feed === firstFeed && panel.video.isReadyForDisplay, "Closing one pin leaves its peer live")
            print("PASS independent live pins, placement and isolated close")
            let after = try await SCShareableContent.currentProcess
            let sw = after.windows.first { Int($0.windowID) == pv.windowNumber }!
            let conf = SCStreamConfiguration()
            conf.ignoreShadowsSingleWindow = true
            conf.showsCursor = false
            conf.width = 320
            conf.height = 480
            @MainActor func verify(_ channel: Int, _ label: String) async throws {
                for attempt in 0..<10 {
                    try await Task.sleep(for: .milliseconds(120))
                    let pic: CGImage
                    do {
                        pic = try await SCScreenshotManager.captureImage(
                            contentFilter: SCContentFilter(desktopIndependentWindow: sw), configuration: conf)
                    } catch let error as NSError where attempt < 3 && error.domain == SCStreamError.errorDomain &&
                        error.code == SCStreamError.Code.internalError.rawValue {
                        print("Retrying temporary test screenshot failure", error.code)
                        continue
                    }
                    let image = NSBitmapImageRep(cgImage: pic)
                    let good = [(20, 180), (160, 240), (295, 380)].allSatisfy { x, y in
                        let color = image.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                        return [color.redComponent, color.greenComponent, color.blueComponent][channel] > 0.8
                    }
                    if good || attempt == 9 {
                        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "test/preview.png"))
                        check(good, "\(label) at both edges and center. Video frame \(panel.video.frame)")
                        print("PASS", label)
                        return
                    }
                }
            }
            let supported = AXIsProcessTrusted() && WindowTarget.setPoint != nil
            check(!pv.isKeyWindow && pv.canBecomeKey == supported && toggle.state == (supported ? .on : .off),
                  "Default interaction must leave keyboard focus alone")
            print("PASS new pin defaults to interaction when supported without taking keyboard focus")
            try await verify(0, "Live before input")
            @MainActor func click(_ point: CGPoint) {
                func mouse(_ type: NSEvent.EventType) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pv.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                }
                app.postEvent(mouse(.leftMouseUp), atStart: true)
                pv.sendEvent(mouse(.leftMouseDown))
            }
            @MainActor func clickPointer() async throws {
                let button = canvas.convert(toggle.bounds, from: toggle)
                let center = CGPoint(x: button.midX, y: button.midY)
                let move = NSEvent.mouseEvent(with: .mouseMoved, location: center, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pv.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
                canvas.mouseEntered(with: move)
                try await Task.sleep(for: .milliseconds(200))
                check(canvas.hitTest(center) === toggle, "Pointer is reachable")
                click(center)
            }
            corner.layer?.backgroundColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1).cgColor
            try await verify(1, "Live while interacting")
            if toggle.state == .on { try await clickPointer() }
            click(CGPoint(x: 180, y: 155))
            try await Task.sleep(for: .milliseconds(160))
            check(!pv.isKeyWindow && !pv.canBecomeKey && toggle.state == .off, "Back to view-only")
            corner.layer?.backgroundColor = NSColor.blue.cgColor
            try await verify(2, "Live after input is disabled")
            // Only the test changes the source. The capture buffer keeps its initial size.
            win.setContentSize(CGSize(width: 340, height: 320))
            corner.layer?.backgroundColor = NSColor.red.cgColor
            try await verify(0, "Right-side chat after source narrows")
            win.setContentSize(CGSize(width: 640, height: 280))
            corner.layer?.backgroundColor = NSColor.blue.cgColor
            try await verify(2, "Bottom edge after source widens")
            check(pv.frame == frameBefore, "Source resize did not move the preview")
            win.setFrame(sourceBefore, display: true)
            session.refresh(force: true)
            corner.layer?.backgroundColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1).cgColor
            try await verify(1, "Restored source and refreshed capture")
            check(panel.video.isReadyForDisplay, "Renderer has a picture")
            try await checkZoom(pv, screen: s)
            let notice = canvas.subviews.first { $0.identifier?.rawValue == "sourceNotice" } as! NSButton
            func interruption(_ code: SCStreamError.Code) -> NSError {
                NSError(domain: SCStreamError.errorDomain, code: code.rawValue)
            }
            let useInput = supported
            @MainActor func checkReconnect(_ channel: Int, _ label: String, enabled: Bool) async throws {
                for _ in 0..<70 {
                    if toggle.isEnabled && notice.isHidden && session.feed?.receivingFrames == true { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                check(toggle.state == (enabled ? .on : .off) && toggle.isEnabled && notice.isHidden && pv.isVisible &&
                      !pv.isKeyWindow && pv.canBecomeKey == enabled,
                      "Reconnect respects the pointer choice without stealing focus")
                try await verify(channel, label)
            }
            if useInput {
                try await clickPointer()
                let event = NSEvent.mouseEvent(with: .leftMouseDown,
                    location: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pv.windowNumber,
                    context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
                @MainActor func dragEvent(_ type: NSEvent.EventType, _ dx: CGFloat) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: CGPoint(x: event.locationInWindow.x + dx, y: event.locationInWindow.y),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pv.windowNumber,
                        context: nil, eventNumber: 3, clickCount: 1, pressure: 1)!
                }
                let original = pv.frame
                let prior = UserDefaults.standard.object(forKey: "DragSensitivity")
                defer { UserDefaults.standard.set(prior, forKey: "DragSensitivity") }
                UserDefaults.standard.removeObject(forKey: "DragSensitivity")
                check(DragSensitivity.current == .balanced, "Balanced default")
                for mode in DragSensitivity.allCases {
                    DragSensitivity.current = mode
                    check(DragSensitivity.current == mode, "Preference round trip")
                    let outline = canvas.layer?.borderWidth
                    canvas.mouseDown(with: event)
                    canvas.mouseDragged(with: dragEvent(.leftMouseDragged, mode == .instant ? 3 : 5))
                    check(pv.frame == original, "Ignore slight movement")
                    if mode != .instant {
                        try await Task.sleep(for: .milliseconds(mode.milliseconds + 45))
                        check(canvas.layer?.animation(forKey: "pinLift") != nil, "Lift starts before any drag")
                        check(canvas.layer?.borderWidth == outline, "No ready highlight")
                    }
                    canvas.mouseDragged(with: dragEvent(.leftMouseDragged, -35))
                    check(canvas.layer?.borderWidth == outline && canvas.layer?.animation(forKey: "grabReady") == nil,
                          "No border flash while moving")
                    try await Task.sleep(for: .milliseconds(255))
                    let moving = canvas.layer!.presentation()!
                    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                        check(abs(moving.transform.m11 - 0.86) < 0.01, "Pin shrinks while moving")
                    }
                    if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                        check(abs(moving.opacity - 0.76) < 0.02, "Pin becomes translucent")
                    }
                    check(pv.frame.size == original.size, "Lift preserves geometry")
                    canvas.mouseUp(with: dragEvent(.leftMouseUp, 0))
                    try await Task.sleep(for: .milliseconds(250))
                    let resting = canvas.layer!.presentation()!
                    check(resting.opacity == 1 && CATransform3DIsIdentity(resting.transform), "Release restores pin")
                    check(abs(pv.frame.minX - original.minX + 35) < 1 && toggle.state == .on, "Move the pin")
                    check(corner.downs.isEmpty && corner.ups.isEmpty, "Moving the pin never clicks the source")
                    pv.setFrame(original, display: true)
                    canvas.mouseDown(with: event)
                    try await Task.sleep(for: .milliseconds(max(50, mode.milliseconds - 45)))
                    canvas.mouseUp(with: dragEvent(.leftMouseUp, 0))
                    try await Task.sleep(for: .milliseconds(200))
                    check(corner.downs.count == 1 && corner.ups.count == 1, "Quick click still reaches the source")
                    corner.downs.removeAll()
                    corner.ups.removeAll()
                    print("PASS", mode.rawValue, "immediate lift, no flash, settle and click")
                }
                DragSensitivity.current = .balanced
                canvas.mouseDown(with: event)
                canvas.mouseDragged(with: dragEvent(.leftMouseDragged, 6))
                canvas.mouseDragged(with: dragEvent(.leftMouseDragged, 0))
                for _ in 0..<40 {
                    if !corner.downs.isEmpty { break }
                    try await Task.sleep(for: .milliseconds(25))
                }
                check(corner.downs.count == 1, "Mouse down received before moving the source")
                win.setFrameOrigin(CGPoint(x: sourceBefore.maxX + 20, y: sourceBefore.minY))
                try await Task.sleep(for: .milliseconds(150))
                panel.hide()
                for _ in 0..<40 {
                    if !corner.ups.isEmpty { break }
                    try await Task.sleep(for: .milliseconds(25))
                }
                check(corner.ups.count == 1 && near(corner.ups[0], corner.downs[0]),
                      "Mouse release after source moves, downs \(corner.downs) ups \(corner.ups)")
                print("PASS interrupted drag releases in the moved source window")
                win.setFrame(sourceBefore, display: true)
                panel.show()
                try await Task.sleep(for: .milliseconds(200))
            }
            let initialFeed = session.feed
            session.interrupted(interruption(.internalError))
            check(pv.isVisible && toggle.isEnabled == useInput && toggle.state == (useInput ? .on : .off) && !pv.canBecomeKey &&
                  !notice.isHidden && !notice.isEnabled && initialFeed?.receivingFrames == false,
                  "Stream loss keeps panel and disables interaction")
            corner.layer?.backgroundColor = NSColor.red.cgColor
            try await checkReconnect(0, "Automatic recovery preserves interaction", enabled: useInput)
            check(session.feed !== initialFeed, "Replacement stream installed")
            session.interrupted(interruption(.internalError))
            check(!notice.isHidden && notice.isEnabled && notice.title.contains("Retry") && !pv.canBecomeKey,
                  "Rapid errors require manual retry")
            if useInput { toggle.performClick(nil) }
            notice.performClick(nil)
            corner.layer?.backgroundColor = NSColor.blue.cgColor
            try await checkReconnect(2, "Manual retry respects opt-out during interruption", enabled: false)
            var userStopped = false
            session.onUserStop = { userStopped = true }
            session.interrupted(interruption(.userStopped))
            session.refresh(force: true)
            try await Task.sleep(for: .milliseconds(600))
            check(userStopped && session.feed == nil && !pv.isVisible && !reselected, "User stop never retries")
            print("PASS user stop respected")
            try await Task.sleep(for: .milliseconds(220))
            check(!pv.isVisible && win.frame == sourceBefore, "Stable source after close")
            check(NSScreen.screens.map { $0.frame } == screensBefore, "Display layout unchanged")
            print("PASS stable preview, source and screen layout")

            // Close an actual source. Depending on the OS, the stream may
            // stop with an error or simply stop producing any new frames.
            var disposable: NSWindow? = NSWindow(contentRect: sourceBefore, styleMask: [.borderless],
                                                 backing: .buffered, defer: false)
            disposable?.isReleasedWhenClosed = false
            disposable?.backgroundColor = .systemPurple
            disposable?.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(260))
            let item = try await SCShareableContent.currentProcess.windows.first {
                Int($0.windowID) == disposable?.windowNumber
            }!
            let second = PinSession(panel: panel, target: WindowTarget(id: item.windowID, pid: getpid()),
                                    name: "Disposable", filter: SCContentFilter(desktopIndependentWindow: item))
            try await second.connect()
            panel.show()
            try await Task.sleep(for: .milliseconds(260))
            check(toggle.state == (supported ? .on : .off) && !pv.isKeyWindow, "New pin resets prior opt-out")
            disposable?.close()
            disposable = nil
            for _ in 0..<45 {
                if !notice.isHidden && notice.title.contains("Reselect") { break }
                try await Task.sleep(for: .milliseconds(80))
            }
            check(second.feed == nil && pv.isVisible && !toggle.isEnabled && !notice.isHidden &&
                  notice.title.contains("Reselect"), "Closed source offers reselect, got \(notice.title)")
            notice.performClick(nil)
            check(reselected, "Reselect opens picker callback")
            second.close()
            print("PASS closed source disables input and offers reselect")
            try await Task.sleep(for: .milliseconds(220))
            let finalPin = PinSession(panel: panel, target: WindowTarget(id: w.windowID, pid: getpid()),
                                      name: "Test", filter: SCContentFilter(desktopIndependentWindow: w))
            try await finalPin.connect()
            panel.show()
            finalPin.interrupted(interruption(.failedApplicationConnectionInterrupted))
            finalPin.close()
            try await Task.sleep(for: .milliseconds(700))
            check(!pv.isVisible && finalPin.feed == nil, "Close cancels delayed reconnect")
            print("PASS closing during recovery prevents reopening")
            exit(0)
        } catch { print(error); exit(4) }
    }
    app.run()
}
