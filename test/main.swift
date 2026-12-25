import AppKit
import ScreenCaptureKit
import AVFoundation

func check(_ success: Bool, _ message: String) {
    guard success else {
        print("FAIL", message)
        exit(1)
    }
}

func near(_ lhs: CGPoint, _ rhs: CGPoint, tolerance: CGFloat = 1) -> Bool {
    abs(lhs.x - rhs.x) < tolerance && abs(lhs.y - rhs.y) < tolerance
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
    var tracker = PictureActivity()
    check(!tracker.unchanged(1, at: 5), "Initial picture")
    check(!tracker.unchanged(1, at: 7.9), "Ignore short pauses")
    check(tracker.unchanged(1, at: 8), "Repeated frames are still")
    check(!tracker.unchanged(2, at: 8.1), "Updated picture clears notice")
    check(!tracker.unchanged(nil, at: 20), "No guess for an unsupported buffer")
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
    print("PASS frozen frame detection and crop isolation in three pixel formats")
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        checkLayout()
        checkActivity()
        guard let s = NSScreen.main else { exit(1) }
        let picker = Picker()
        var canceled = false
        picker.start { screen, _ in canceled = screen == nil }
        picker.cancel()
        check(canceled, "Picker cancel")

        let win = NSWindow(contentRect: CGRect(x: 120, y: 160, width: 520, height: 320),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.backgroundColor = .black
        let corner = NSView(frame: CGRect(x: 360, y: 0, width: 160, height: 240))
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
        let panel = Preview(screen: s, selection: box, onClose: {}, onReselect: {})
        panel.setCrop(crop)
        panel.setTarget(WindowTarget(id: UInt32(win.windowNumber), pid: getpid()))
        let sourceBefore = win.frame
        let screensBefore = NSScreen.screens.map { $0.frame }
        let pv = NSApp.windows.first { $0.title == "Live Preview" }!
        let frameBefore = pv.frame
        let canvas = pv.contentView!
        let toggle = canvas.subviews.flatMap(\.subviews).first {
            $0.identifier?.rawValue == "interactionToggle"
        } as! NSButton
        check(toggle.image != nil && toggle.state == .off && !pv.canBecomeKey, "View-only by default")
        let feed = Feed(panel) { print("Capture error", $0); exit(3) }
        panel.watch { [weak feed] in feed?.receivingFrames == true }
        do {
            let content = try await SCShareableContent.currentProcess
            let w = content.windows.first { Int($0.windowID) == win.windowNumber }!
            try await feed.start(SCContentFilter(desktopIndependentWindow: w), area: nil)
            panel.show()
            try await Task.sleep(for: .milliseconds(500))
            check(pv.frame == frameBefore && win.frame == sourceBefore, "Stable preview and source")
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
                    let pic = try await SCScreenshotManager.captureImage(
                        contentFilter: SCContentFilter(desktopIndependentWindow: sw), configuration: conf)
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
            if AXIsProcessTrusted() {
                try await clickPointer()
                check(toggle.state == .on && toggle.image != nil && pv.canBecomeKey, "Interactive")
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
            feed.refresh(force: true)
            corner.layer?.backgroundColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1).cgColor
            try await verify(1, "Restored source and refreshed capture")
            check(panel.video.isReadyForDisplay, "Renderer has a picture")
            feed.stop()
            panel.dismiss()
            try await Task.sleep(for: .milliseconds(220))
            check(!pv.isVisible && win.frame == sourceBefore, "Stable source after close")
            check(NSScreen.screens.map { $0.frame } == screensBefore, "Display layout unchanged")
            print("PASS stable preview, source and screen layout")
            exit(0)
        } catch { print(error); exit(4) }
    }
    app.run()
}
