import AppKit
import ScreenCaptureKit
import AVFoundation

enum Failure: Error { case chrome, unexpectedProcess, missingSource, transition, preview, frozen, staleInput }

func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

@MainActor
func test() async -> Int32 {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let title = "Pinlight-" + UUID().uuidString
    let page = folder.appendingPathComponent("timer.html")
    let profile = folder.appendingPathComponent("profile")
    let driver = NSWindow(contentRect: CGRect(x: 90, y: 100, width: 500, height: 250),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    driver.title = "Pinlight · Verifying another desktop"
    driver.collectionBehavior = .fullScreenPrimary
    driver.backgroundColor = .darkGray
    driver.isReleasedWhenClosed = false
    var owned: NSRunningApplication?
    var pin: PinSession?
    var result: Int32 = 1
    do {
        guard let live = LiveApp(URL(fileURLWithPath: "/Applications/Google Chrome.app")) else {
            throw Failure.chrome
        }
        let existing = Set(live.running.map(\.processIdentifier))
        let html = """
        <!doctype html><title>\(title)</title>
        <style>
        body { color:white; font: bold 64px system-ui; text-align:center; padding-top:12vh }
        input { caret-color:transparent;color:white; position:fixed; top:0; right:0; width:35%; height:100%; background:#263d58 }
        </style>
        <body><span></span><input><script>
        const field = document.querySelector('input');
        let running = true;
        field.onclick = () => { running = false; document.title = 'Pinlight click'; };
        field.oninput = () => {
          document.title = 'Pinlight typed ' + field.value;
          if (field.value === 'abcd') field.style.backgroundColor = 'lime';
        };
        function draw(t) {
          document.body.style.backgroundColor = 'hsl(' + (t/7 % 360) + ' 62% 36%)';
          document.querySelector('span').textContent = Math.floor(t);
          if (!running) return;
          requestAnimationFrame(draw);
        }
        requestAnimationFrame(draw);
        </script></body>
        """
        try html.write(to: page, atomically: true, encoding: .utf8)
        let passive = CommandLine.arguments.contains("--passive")
        let suite = "Pinlight.SpaceTest." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        LivePreferences(defaults: store).set(true, id: live.id, name: live.name)
        let saved = LivePreferences(defaults: UserDefaults(suiteName: suite)!).saved
        let fullscreenSource = CommandLine.arguments.contains("--fullscreen-source")
        if fullscreenSource {
            driver.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            await wait(0.5)
        }
        let config = live.configuration(restore: false, keepLive: saved[live.id] != nil)
        config.activates = !passive
        config.createsNewApplicationInstance = true
        config.arguments += ["--user-data-dir=" + profile.path, "--no-first-run", "--no-default-browser-check",
                             "--disable-background-networking", "--window-size=820,540", "--app=" + page.absoluteString]
        let browser = try await NSWorkspace.shared.openApplication(at: live.url, configuration: config)
        let pid = browser.processIdentifier
        guard pid > 0, !existing.contains(pid) else { throw Failure.unexpectedProcess }
        owned = browser
        var source: SCWindow?
        for _ in 0..<70 {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            source = content.windows.first { $0.owningApplication?.processID == pid && $0.title == title && $0.frame.height > 200 }
            if source != nil { break }
            await wait(0.15)
        }
        if fullscreenSource {
            browser.activate(options: [])
            await wait(0.7)
            let chromeApp = AXUIElementCreateApplication(pid)
            var requested = false
            for _ in 0..<30 {
                var value: CFTypeRef?
                AXUIElementCopyAttributeValue(chromeApp, kAXWindowsAttribute as CFString, &value)
                if let chrome = (value as? [AXUIElement])?.first,
                   AXUIElementSetAttributeValue(chrome, "AXFullScreen" as CFString, kCFBooleanTrue) == .success {
                    requested = true
                    break
                }
                await wait(0.1)
            }
            guard requested else { print("Chrome did not enter full screen"); throw Failure.transition }
            await wait(1.8)
            let all = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            source = all.windows.first { $0.owningApplication?.processID == pid && $0.title == title && $0.frame.width >= NSScreen.main!.frame.width - 2 }
        }
        guard let source, let screen = NSScreen.main else { throw Failure.missingSource }
        let target = WindowTarget(id: source.windowID, pid: pid)
        if !passive {
            browser.activate(options: [])
            await wait(1.0)
        }
        // During a Space animation macOS reports a sliding screen offset.
        // Establish the baseline only after the test window settles.
        var baseline = target.frame()
        var stable = 0
        for _ in 0..<40 {
            await wait(0.1)
            let current = target.frame()
            stable = current == baseline && current?.intersects(CGDisplayBounds(CGMainDisplayID())) == true ? stable + 1 : 0
            baseline = current
            if stable >= 5 { break }
        }
        guard stable >= 5 else { throw Failure.transition }
        let before = baseline
        let displays = NSScreen.screens.map(\.frame)
        let moving = CGRect(x: 0.08, y: 0.38, width: 0.25, height: 0.26)
        let selection = moving.applying(CGAffineTransform(scaleX: source.frame.width, y: source.frame.height))
        let panel = Preview(screen: screen, selection: selection, onClose: {}, onReselect: {})
        panel.setCrop(moving)
        let session = PinSession(panel: panel, target: target, name: "Timer",
                                 filter: SCContentFilter(desktopIndependentWindow: source))
        pin = session
        try await session.connect()
        panel.show()
        await wait(0.8)
        print("Start · source on current desktop", target.onDesktop, "size", source.frame.size)
        guard let window = NSApp.windows.first(where: { $0.title == "Live Preview" }),
              let rendered = try await SCShareableContent.currentProcess.windows.first(where: {
                  Int($0.windowID) == window.windowNumber
              }) else { throw Failure.preview }
        let filter = SCContentFilter(desktopIndependentWindow: rendered)
        let snapshot = SCStreamConfiguration()
        snapshot.width = 160
        snapshot.height = 100
        snapshot.ignoreShadowsSingleWindow = true
        snapshot.showsCursor = false
        let switched = !passive && !fullscreenSource && target.onDesktop
        if fullscreenSource {
            driver.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        if !switched {
            print("Watching a source on another desktop without moving focus")
            for _ in 0..<100 {
                if !target.onDesktop && window.isOnActiveSpace && window.occlusionState.contains(.visible) { break }
                await wait(0.1)
            }
        } else {
            guard target.onDesktop else { throw Failure.transition }
            driver.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            await wait(0.8)
            driver.toggleFullScreen(nil)
            for _ in 0..<60 {
                if !target.onDesktop && window.isOnActiveSpace && window.occlusionState.contains(.visible) { break }
                await wait(0.1)
            }
            await wait(0.6)
        }
        session.refresh()
        var pictures = Set<UInt64>()
        var colors = Set<Int>()
        var lastChange = 0
        for i in 0..<32 {
            await wait(0.18)
            guard !target.onDesktop, window.isOnActiveSpace, window.occlusionState.contains(.visible),
                  !switched || driver.styleMask.contains(.fullScreen) else {
                print("Transition interrupted", i, target.onDesktop, window.isOnActiveSpace, window.occlusionState, driver.styleMask.contains(.fullScreen))
                throw Failure.transition
            }
            guard let buffer = panel.video.sampleBufferRenderer.displayedPixelBuffer(),
                  let viewport = panel.video.superlayer?.bounds.size else {
                print("No preview buffer at", i)
                throw Failure.preview
            }
            guard let signature = PictureActivity.sample(buffer, video: panel.video.frame, viewport: viewport) else {
                print("Sample failed", i, CVPixelBufferGetPixelFormatType(buffer), panel.video.frame, viewport)
                throw Failure.preview
            }
            if pictures.insert(signature).inserted { lastChange = i }
            guard i - lastChange < 5 else { throw Failure.frozen }
            if i % 5 == 0 {
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: snapshot)
                let bitmap = NSBitmapImageRep(cgImage: image)
                guard let pixel = bitmap.colorAt(x: 35, y: 64)?.usingColorSpace(.sRGB) else {
                    print("Preview color missing", i, image.width, image.height)
                    throw Failure.preview
                }
                colors.insert(Int(pixel.redComponent*255)*65536 + Int(pixel.greenComponent*255)*256 + Int(pixel.blueComponent*255))
            }
        }
        print("Hidden source ·", pictures.count, "distinct buffers out of 32 ·", colors.count, "distinct preview samples out of 7")
        guard pictures.count >= 28, colors.count >= 5 else { throw Failure.frozen }
        if CommandLine.arguments.contains("--visual-only") {
            guard target.frame() == before, displays == NSScreen.screens.map(\.frame) else { throw Failure.transition }
            print("PASS moving preview on another desktop with unchanged window and displays")
            result = 0
        } else {
            // A moving page can still contain a frozen selection. Keep the rest
            // of the page animating so that fresh stream callbacks keep arriving.
            guard let canvas = window.contentView,
                  let notice = canvas.subviews.first(where: { $0.identifier?.rawValue == "sourceNotice" }) as? NSButton,
                  let toggle = canvas.subviews.flatMap(\.subviews).first(where: {
                      $0.identifier?.rawValue == "interactionToggle"
                  }) as? NSButton else { throw Failure.preview }
            let interaction = AXIsProcessTrusted() && toggle.isEnabled
            if interaction { toggle.performClick(nil) }
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: .init(x: canvas.bounds.midX, y: canvas.bounds.midY),
                                   modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                   clickCount: 1, pressure: 1)!
            }
            func pageResult() -> String {
                let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, target.id) as? [[String:Any]]
                return rows?.first?[kCGWindowName as String] as? String ?? ""
            }
            func expect(_ expected: String) async throws {
                for _ in 0..<30 {
                    if !target.onDesktop && pageResult() == expected { print("PASS", expected); return }
                    await wait(0.05)
                }
                print("FAIL expected", expected, "got", pageResult(), "on desktop", target.onDesktop,
                      "key", window.isKeyWindow, "target focused", target.focused(),
                      "frames", session.feed?.receivingFrames == true)
                throw Failure.staleInput
            }
            func typeLetter(_ letter: String, code: UInt16) {
                for down in [true, false] {
                    let key = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false,
                        keyCode: code)!
                    window.sendEvent(key)
                }
            }
            panel.setCrop(moving.offsetBy(dx: 0.64, dy: 0))
            await wait(4.2)
            guard !target.onDesktop, notice.isHidden, interaction else { throw Failure.staleInput }
            // Verify delivery inside Chrome, not just the panel's key status.
            window.sendEvent(mouse(.leftMouseDown))
            window.sendEvent(mouse(.leftMouseUp))
            try await expect("Pinlight click")
            typeLetter("a", code: 0)
            try await expect("Pinlight typed a")
            for i in 0..<41 {
                await wait(0.2)
                if !window.isKeyWindow {
                    print("Focus lost after", i, "ticks. Test window active", driver.isKeyWindow, "active app", NSApp.isActive, "toggle", toggle.state.rawValue)
                    throw Failure.transition
                }
            }
            guard !target.onDesktop, session.feed?.acceptsInput == true else { throw Failure.staleInput }
            typeLetter("b", code: 11)
            try await expect("Pinlight typed ab")
            typeLetter("c", code: 8)
            typeLetter("d", code: 2)
            try await expect("Pinlight typed abcd")
            var renderedInput = false
            for _ in 0..<10 {
                await wait(0.12)
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: snapshot)
                let bitmap = NSBitmapImageRep(cgImage: image)
                if let pixel = bitmap.colorAt(x: 95, y: 63)?.usingColorSpace(.sRGB),
                   pixel.greenComponent > 0.8 && pixel.redComponent < 0.6 {
                    renderedInput = true
                    break
                }
            }
            print("Input picture updated", renderedInput, "source on current desktop", target.onDesktop)
            guard renderedInput, !target.onDesktop else { throw Failure.frozen }
            print("PASS rendered preview reflects text entered after idle")
            toggle.performClick(nil)
            if switched {
                driver.toggleFullScreen(nil)
                await wait(1.3)
            }
            guard !switched || target.onDesktop, target.frame() == before, displays == NSScreen.screens.map(\.frame) else {
                print("Return interrupted", target.onDesktop, before as Any, target.frame() as Any)
                throw Failure.transition
            }
            print("PASS live preview, same source window and display layout")
            result = 0
        }
    } catch { print("FAIL", error) }
    pin?.close()
    if driver.styleMask.contains(.fullScreen) { driver.toggleFullScreen(nil); await wait(1.3) }
    driver.orderOut(nil)
    if let owned {
        owned.terminate()
        for _ in 0..<50 {
            if owned.isTerminated { break }
            await wait(0.1)
        }
        if owned.isTerminated && folder.lastPathComponent.hasPrefix("pinlight-spaces.") {
            try? FileManager.default.removeItem(at: profile)
        }
    }
    return result
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
Task { @MainActor in exit(await test()) }
app.run()
