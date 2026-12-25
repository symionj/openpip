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
            ($0["kCGWindowName"] as? String)?.contains("Pinlight") == true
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
    check(AXIsProcessTrusted(), "Accessibility enabled")
    browser.activate(options: [])
    await wait(1)
    if !CommandLine.arguments.contains("--window") {
        var value: CFTypeRef?
        let chrome = AXUIElementCreateApplication(pid)
        AXUIElementCopyAttributeValue(chrome, kAXWindowsAttribute as CFString, &value)
        guard let window = (value as? [AXUIElement])?.first,
              AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanTrue) == .success
        else { print("Could not enter full screen"); exit(2) }
        await wait(1.8)
        check(target.frame()?.width == NSScreen.main?.frame.width, "Full-screen Chrome")
    }
    guard let f = target.frame() else { exit(2) }
    let selection = CGRect(x: 0, y: 0, width: f.width, height: f.height)
    let preview = Preview(screen: NSScreen.main!, selection: selection, onClose: { exit(0) }, onReselect: {})
    preview.setCrop(Region.crop(selection, in: CGRect(origin: .zero, size: f.size)))
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let source = content.windows.first(where: { $0.windowID == id }) else { exit(2) }
    let pin = PinSession(panel: preview, target: target, name: "Aim",
                         filter: SCContentFilter(desktopIndependentWindow: source))
    do { try await pin.connect() } catch { print(error); exit(2) }
    let scale = min(0.65, NSScreen.main!.visibleFrame.width * 0.85 / f.width)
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
    panel.setContentSize(CGSize(width: f.width * scale, height: f.height * scale))
    panel.center()
    button.performClick(nil)
    check(button.state == .on, "Interaction enabled")
    if CommandLine.arguments.contains("--play") {
        while panel.isVisible && !browser.isTerminated { await wait(0.25) }
        exit(0)
    }
    await wait(0.6)
    guard let rendered = try? await SCShareableContent.currentProcess.windows.first(where: {
        Int($0.windowID) == panel.windowNumber
    }) else { exit(2) }
    let filter = SCContentFilter(desktopIndependentWindow: rendered)
    let config = SCStreamConfiguration()
    config.width = Int(canvas.bounds.width * 2)
    config.height = Int(canvas.bounds.height * 2)
    config.ignoreShadowsSingleWindow = true
    config.showsCursor = false
    var worst = 0.0
    for shot in 1...9 {
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              let point = greenCenter(image, in: canvas.bounds) else {
            print("No target visible", shot); exit(2)
        }
        panel.sendEvent(pointer(.leftMouseDown, point))
        panel.sendEvent(pointer(.leftMouseUp, point))
        for _ in 0..<30 {
            await wait(0.05)
            if title().hasPrefix("Pinlight Aim \(shot) ") { break }
        }
        let parts = title().split(separator: " ")
        guard parts.count >= 4, Int(parts[2]) == shot, let distance = Double(parts[3]) else {
            print("Shot did not reach play area", shot, title()); exit(3)
        }
        print("Shot", shot, "distance from center", distance, "px")
        worst = max(worst, distance)
        await wait(0.3)
    }
    pin.close()
    check(worst <= 3, "All nine clicks within 3 page pixels")
    exit(0)
}
app.run()

// Measure what the user sees independently of Pinlight's coordinate conversion.
func greenCenter(_ image: CGImage, in bounds: CGRect) -> CGPoint? {
    let w = image.width, h = image.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var sx = 0, sy = 0, count = 0
    for y in 0..<h {
        for x in 0..<w {
            let i = (y*w+x)*4
            if bytes[i] < 155 && bytes[i+1] > 220 && bytes[i+2] < 185 {
                sx += x; sy += y; count += 1
            }
        }
    }
    guard count > 80 else { return nil }
    return CGPoint(x: (CGFloat(sx)/CGFloat(count)+0.5)*bounds.width/CGFloat(w),
                   y: bounds.height-(CGFloat(sy)/CGFloat(count)+0.5)*bounds.height/CGFloat(h))
}
