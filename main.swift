import AppKit
import ScreenCaptureKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var icon: NSStatusItem!
    private let picker = Picker()
    private let shortcut = AreaShortcut()
    private let minimizeShortcut = AreaShortcut(minimize: true)
    private var pins: [PinSession] = []
    private var pending: PinSession?
    private var generation = 0
    private var detaching = false
    private var launching = false
    private var checkingPicture = false
    private let livePreferences = LivePreferences(defaults: .standard)
    private var launchCheck: Task<Void, Never>?
    private var offered = Set<NSRunningApplication>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        icon.button?.target = self
        icon.button?.action = #selector(click)
        icon.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let center = NSWorkspace.shared.notificationCenter
        for change in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                       NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self,selector:#selector(workspaceChanged),name:change,object:nil)
        }
        if !CommandLine.arguments.contains("--check-access") && !UserDefaults.standard.bool(forKey:"ShortcutDisabled") {
            enableShortcut()
        }
        refresh()
        if CommandLine.arguments.contains("--check-access") {
            print("Screen:",CGPreflightScreenCaptureAccess(),"Control:",AXIsProcessTrusted())
            fflush(stdout)
        } else {
            center.addObserver(self, selector: #selector(appLaunched(_:)),
                               name: NSWorkspace.didLaunchApplicationNotification, object: nil)
            scheduleLiveCheck()
        }
    }

    private func enableShortcut() {
        shortcut.start { [weak self] in
            guard let self, NSApp.modalWindow == nil, !self.picker.isActive else {return}
            self.selectArea()
        }
    }

    @objc private func toggleShortcut() {
        if shortcut.registered {
            shortcut.stop()
        } else {
            enableShortcut()
            if !shortcut.registered {
                alert("⌘⇧4 is in use", "Check Keyboard → Keyboard Shortcuts → Screenshots in System Settings, or free the shortcut in another app. You can still click openpip to select an area.")
                return
            }
        }
        UserDefaults.standard.set(!shortcut.registered, forKey:"ShortcutDisabled")
        refresh()
    }

    private func menuBarIcon() -> NSImage? {
        let fallback = NSImage(systemSymbolName: pins.isEmpty ? "pip" : "pip.fill", accessibilityDescription: "openpip")
        guard let url = Bundle.main.url(forResource: "Focus@2x", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return fallback }
        image.size = NSSize(width:18,height:18)
        image.isTemplate = true
        image.accessibilityDescription = "openpip"
        return image
    }

    private func refresh() {
        if pins.isEmpty {
            minimizeShortcut.stop()
        } else if !minimizeShortcut.registered {
            minimizeShortcut.start { [weak self] in self?.toggleAll() }
        }
        icon.button?.image = menuBarIcon()
        let key = shortcut.registered ? " or press ⌘⇧4" : ""
        icon.button?.toolTip = "openpip • Click" + key + " to select • Right-click for options"
    }

    @objc private func click() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            options()
        } else if event?.modifierFlags.contains(.option) == true { pinTab() }
        else { selectArea() }
    }
    @objc private func workspaceChanged() {
        for pin in pins { pin.refresh() }
    }
    private func selectedPin(_ item: NSMenuItem) -> PinSession? {
        guard let id = item.representedObject as? UUID else { return nil }
        return pins.first { $0.id == id }
    }
    @objc private func refreshPreview(_ item: NSMenuItem) { selectedPin(item)?.refresh(force: true) }
    @objc private func bringForward(_ item: NSMenuItem) { selectedPin(item)?.panel.bringForward() }
    @objc private func toggleAll() {
        guard !picker.isActive, NSApp.modalWindow == nil else { return }
        Preview.toggleAll(pins.map { $0.panel })
    }
    @objc private func toggleBubble(_ item: NSMenuItem) {
        selectedPin(item)?.panel.toggleBubble()
    }
    @objc private func closePreview(_ item: NSMenuItem) {
        if let pin = selectedPin(item) { close(pin.id) }
    }
    @objc private func reselectPreview(_ item: NSMenuItem) { selectedPin(item)?.panel.reselect() }

    @objc private func chooseDragSensitivity(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let mode = DragSensitivity(rawValue: name) else { return }
        DragSensitivity.current = mode
    }

    private func options() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector? = nil, _ checked: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
        }
        add(pins.isEmpty ? "openpip" : "openpip · \(pins.count) " + (pins.count == 1 ? "pin" : "pins"))
        if !CGPreflightScreenCaptureAccess() {
            add("Screen Recording Settings…", #selector(openPrivacy))
        }
        add(pins.isEmpty ? "Select Area…" : "Add Pin…", #selector(selectArea))
        if shortcut.registered {
            menu.items.last?.keyEquivalent = "4"
            menu.items.last?.keyEquivalentModifierMask = [.command, .shift]
        }
        add("Pin Browser Tab in New Window…", #selector(pinTab))
        menu.items.last?.toolTip = "Option-click openpip with a Chrome or Safari tab open. Moves the tab to its own window."
        menu.addItem(.separator())
        let sensitivity = NSMenu()
        let current = DragSensitivity.current
        for mode in DragSensitivity.allCases {
            let timing = mode == .instant ? "No hold" : "\(mode.milliseconds) ms"
            let item = sensitivity.addItem(withTitle: "\(mode.rawValue) · \(timing)",
                                           action: #selector(chooseDragSensitivity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = mode == current ? .on : .off
            item.toolTip = mode == .instant ? "Drag to move the pin. Click to interact. Choose a timed mode to drag content." :
                "Hold until the hand appears to move the pin. Drag sooner to select text or scrub video."
        }
        menu.addItem(withTitle: "Drag Sensitivity", action: nil, keyEquivalent: "").submenu = sensitivity
        let enabled = livePreferences.enabled
        if launching {
            add("Applying Keep Live…")
        } else {
            add("Keep Live", #selector(toggleLive), enabled)
            menu.items.last?.toolTip = "Keeps every pin updating. openpip asks before restarting compatible apps."
            let plan = LiveApp.plan(enabled: enabled)
            if !plan.restarts.isEmpty {
                add("Review Pending Restarts…", #selector(reviewLive))
            } else if !plan.skipped.isEmpty {
                add("Review Skipped Apps…", #selector(reviewLive))
            }
        }
        menu.addItem(.separator())
        if !pins.isEmpty {
            add(pins.allSatisfy { $0.panel.isBubble } ? "Restore All Pins" : "Minimize All Pins", #selector(toggleAll))
            if minimizeShortcut.registered {
                menu.items.last?.keyEquivalent = "m"
                menu.items.last?.keyEquivalentModifierMask = [.control, .option]
            }
        }
        for (index, pin) in pins.enumerated() {
            let sub = NSMenu()
            menu.addItem(withTitle: "\(index + 1) · \(pin.name)", action: nil, keyEquivalent: "").submenu = sub
            func command(_ title: String, _ action: Selector?) {
                let item = sub.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = pin.id
            }
            command(pin.panel.isBubble ? "Restore Pin" : "Minimize Pin", #selector(toggleBubble(_:)))
            command("Bring to Front", #selector(bringForward(_:)))
            command("Reselect Area…", #selector(reselectPreview(_:)))
            command("Refresh Preview", #selector(refreshPreview(_:)))
            command("Watch for Changes", #selector(toggleWatch(_:)))
            sub.items.last?.state = pin.panel.watching ? .on : .off
            sub.items.last?.toolTip = "An orange dot marks a change after motion settles. Click the pin or bubble to clear it."
            if checkingPicture { command("Checking Picture…", nil) }
            else { command("Check for Picture Changes", #selector(checkPicture(_:))) }
            sub.addItem(.separator())
            command("Close Preview", #selector(closePreview(_:)))
        }
        if pins.count > 1 { add("Close All Pins", #selector(stop)) }
        if !pins.isEmpty { menu.addItem(.separator()) }
        let conflict = !shortcut.registered && !UserDefaults.standard.bool(forKey:"ShortcutDisabled")
        add(conflict ? "⌘⇧4 in use · Try again" : "Use ⌘⇧4 for openpip", #selector(toggleShortcut), shortcut.registered)
        menu.items.last?.toolTip = shortcut.registered
            ? "Turn off to return ⌘⇧4 to Mac screenshots."
            : "Use ⌘⇧4 for area selection while openpip is running."
        add("Open at Login", #selector(login), SMAppService.mainApp.status == .enabled)
        add("How to Use openpip", #selector(help))
        menu.addItem(.separator())
        add("Quit openpip", #selector(quit))
        if let button = icon.button {
            menu.popUp(positioning:nil, at:NSPoint(x:0,y:button.bounds.maxY+4), in:button)
        }
    }

    @objc private func toggleWatch(_ item: NSMenuItem) {
        guard let pin = selectedPin(item) else { return }
        pin.panel.watching.toggle()
        pin.feed?.setWatching(pin.panel.watching)
    }

    @objc private func checkPicture(_ item: NSMenuItem) {
        guard !checkingPicture, let session = selectedPin(item) else { return }
        checkingPicture = true
        Task {
            defer { checkingPicture = false }
            var samples = 0
            var pictures = Set<UInt64>()
            var away = true
            for _ in 0..<16 {
                try? await Task.sleep(for: .milliseconds(160))
                guard pins.contains(where: { $0 === session }) else { return }
                guard let state = session.target.state, session.feed != nil else { break }
                away = away && !state.onDesktop
                let video = session.panel.video
                if let frame = video.sampleBufferRenderer.displayedPixelBuffer(),
                   let viewport = video.superlayer?.bounds.size,
                   let signature = PictureActivity.sample(frame, video: video.frame, viewport: viewport) {
                    pictures.insert(signature)
                    samples += 1
                }
            }
            guard samples >= 12 else {
                alert("Couldn’t check the picture", "Refresh the preview and try again.")
                return
            }
            let location = away ? "The source was off this desktop throughout the check." :
                "To test across desktops, switch away from the source window and run this check again."
            let result = pictures.count > 1 ? "Picture changed" : "No change detected"
            let detail = pictures.count > 1 ? "\(pictures.count) different pictures in \(samples) checks." :
                "A still page can look frozen. Play a video or scroll the pinned area during the check."
            alert(result, detail + "\n\n" + location)
        }
    }

    @objc private func appLaunched(_ notification: Notification) {
        guard let process = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              process.activationPolicy != .prohibited, let url = process.bundleURL,
              !url.path.contains(".app/Contents/"), LiveApp(url) != nil else { return }
        scheduleLiveCheck()
    }

    private func scheduleLiveCheck() {
        guard livePreferences.enabled else { return }
        launchCheck?.cancel()
        launchCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, livePreferences.enabled else { return }
            guard !launching, !picker.isActive, NSApp.modalWindow == nil else {
                scheduleLiveCheck()
                return
            }
            review(enabled: true, automatic: true)
        }
    }

    @objc private func toggleLive() { review(enabled: !livePreferences.enabled) }
    @objc private func reviewLive() { review(enabled: livePreferences.enabled) }

    private func review(enabled: Bool, automatic: Bool = false) {
        guard !launching else { return }
        var plan = LiveApp.plan(enabled: enabled)
        offered = offered.filter { !$0.isTerminated }
        if automatic {
            plan.restarts.removeAll { offered.contains($0.process) }
            guard !plan.restarts.isEmpty else { return }
        }
        let skipped = plan.skipped.isEmpty ? "" :
            "\n\nSkipped multiple copies, special launches or apps we couldn’t verify — " + plan.skipped.joined(separator: ", ")
        guard !plan.restarts.isEmpty else {
            livePreferences.enabled = enabled
            if !skipped.isEmpty { alert("No apps to restart", skipped.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return
        }
        let prompt = NSAlert()
        prompt.messageText = enabled ? "Restart apps to use Keep Live?" : "Restart apps to turn off Keep Live?"
        let names = plan.restarts.map { $0.app.name }.joined(separator: ", ")
        var message = "openpip will close and reopen these apps — " + names + ".\n\nSave your work first. Unsaved changes and private tabs may be lost."
        if plan.restarts.contains(where: { $0.app.browser }) {
            message += " openpip will ask browsers to restore tabs."
        }
        if enabled { message += "\n\nKeeping windows live on other desktops can use more battery." }
        message += "\n\nChoose Later to save the setting without closing any apps." + skipped
        prompt.informativeText = message
        prompt.addButton(withTitle: "Later")
        prompt.addButton(withTitle: "Restart Listed Apps")
        prompt.addButton(withTitle: automatic ? "Turn Off Keep Live" : "Cancel").keyEquivalent = automatic ? "" : "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        let choice = prompt.runModal()
        if choice == .alertThirdButtonReturn {
            if automatic { review(enabled: false) }
            return
        }
        guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
        livePreferences.enabled = enabled
        offered.formUnion(plan.restarts.map(\.process))
        guard choice == .alertSecondButtonReturn else { return }
        launching = true
        Task {
            defer { launching = false }
            var errors = [String]()
            for restart in plan.restarts {
                do {
                    let opened = try await restart.app.start(restarting: restart.process, keepLive: enabled)
                    offered.insert(opened)
                    for pin in pins where pin.target.pid == restart.process.processIdentifier { close(pin.id) }
                    if LiveApp.mode(pid: opened.processIdentifier) != enabled {
                        errors.append(restart.app.name + " — couldn’t confirm the new setting.")
                    }
                } catch {
                    errors.append(restart.app.name + " — " + error.localizedDescription)
                }
            }
            if !errors.isEmpty { alert("Some apps need attention", errors.joined(separator: "\n")) }
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func login() {
        do {
            let service = SMAppService.mainApp
            if service.status == .enabled { try service.unregister() }
            else {
                if service.status != .requiresApproval { try service.register() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { alert("Couldn’t change Open at Login", error.localizedDescription) }
    }
    @objc private func help() {
        alert("How to pin an area", """
        \(shortcut.registered ? "Press ⌘⇧4 or click openpip." : "Click openpip in the menu bar.") Draw a box for each new pin. Use the viewfinder on a pin to replace just that one. Esc cancels.

        New pins start interactive when Accessibility is allowed. Click a text field to type. Click the green pointer for view-only mode. Drag a corner to resize.

        Click minus to make a bubble. Drag it to a corner or click to restore. Use ⌃⌥M or the menu to minimize or restore all pins.

        Choose Drag Sensitivity in the menu. Hold until the hand appears to move the pin. In Instant mode, dragging always moves the pin. Choose a timed mode to select text or scrub a video.

        Keep Live starts on for supported apps. openpip asks before restarting any apps. Choose “Review Pending Restarts” to apply a change later.
        """)
    }

    private func alert(_ title: String, _ detail: String, settings: Bool = false) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle:settings ? "Open Settings" : "OK")
        if settings { alert.addButton(withTitle:"Cancel") }
        NSApp.activate(ignoringOtherApps:true)
        if alert.runModal() == .alertFirstButtonReturn && settings {
            NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
    private var requestedAccess = false
    @objc private func openPrivacy() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    @objc private func selectArea() {
        guard !detaching, !picker.isActive, screenReady() else {return}
        select(nil)
    }
    @objc private func pinTab() {
        guard !detaching, !picker.isActive, screenReady() else {return}
        let browser = NSWorkspace.shared.frontmostApplication
        detaching = true
        Task {
            defer { detaching = false }
            do {
                try await Task.sleep(for:.milliseconds(150))
                let tab = try await BrowserTab.detach(browser)
                select(tab)
            } catch {
                alert("Couldn’t separate this tab",error.localizedDescription)
            }
        }
    }
    private func screenReady() -> Bool {
        if !CGPreflightScreenCaptureAccess() {
            if requestedAccess {
                openPrivacy()
                return false
            }
            requestedAccess = true
            guard CGRequestScreenCaptureAccess() else { return false }
        }
        return true
    }
    private func select(_ tab: BrowserTab?, replacing oldID: UUID? = nil) {
        guard !picker.isActive else { return }
        generation += 1
        let token = generation
        pending?.close()
        pending = nil
        for pin in pins { pin.panel.hide() }
        picker.start { [weak self] screen, box in
            guard let self, token == self.generation else { return }
            for pin in self.pins { pin.panel.show() }
            guard let screen else { return }
            let region = Region(screen:screen, box:box, fixed:false)
            Task { await self.open(region, token, tab, replacing: oldID) }
        }
    }

    private func open(_ region: Region, _ token: Int, _ tab: BrowserTab?, replacing oldID: UUID?) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly:true)
            guard generation == token else { return }
            let (filter,crop,_,name,target) = try region.source(content)
            if let tab, target?.id != tab.window || target?.pid != tab.pid {
                throw BrowserTab.Problem.selection
            }
            guard let target else { throw CaptureError.window }
            let id = UUID()
            let occupied = pins.filter { $0.id != oldID }.map { $0.panel.frame }
            let panel = Preview(screen: region.screen, selection: region.box, avoiding: occupied,
                onClose: { [weak self] in self?.close(id) },
                onReselect: { [weak self] in
                    guard let self, !self.detaching, !self.picker.isActive,
                          self.pins.contains(where: { $0.id == id }), self.screenReady() else { return }
                    self.select(nil, replacing: id)
                })
            panel.otherBubbles = { [weak self] in
                self?.pins.filter { $0.id != id && $0.panel.isBubble }.map { $0.panel.frame } ?? []
            }
            panel.setCrop(crop)
            let candidate = PinSession(id: id, panel:panel, target:target, name:tab == nil ? name : name + " tab", filter:filter)
            candidate.keepLive = { [weak self] in self?.livePreferences.enabled == true }
            pending = candidate
            candidate.onUserStop = { [weak self] in self?.close(id) }
            try await candidate.connect()
            guard generation == token, pending === candidate else { candidate.close(); return }
            guard candidate.feed != nil else { throw CaptureError.noPicture }
            pending = nil
            if let oldID {
                // A closed pin must not reappear if its replacement was still loading.
                guard let index = pins.firstIndex(where: { $0.id == oldID }) else { candidate.close(); return }
                if !pins[index].panel.watching { panel.watching = false }
                pins[index].close()
                pins[index] = candidate
            } else {
                pins.append(candidate)
            }
            refresh()
            panel.show()
            tab?.returnToPreviousWindow()
        } catch {
            guard generation == token else { return }
            pending?.close()
            pending = nil
            if error is CancellationError { return }
            alert("Couldn’t pin that area", error.localizedDescription, settings: !CGPreflightScreenCaptureAccess())
        }
    }
    private func close(_ id: UUID) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        pins.remove(at: index).close()
        refresh()
    }
    @objc private func stop() {
        generation += 1
        picker.cancel()
        pending?.close()
        pending = nil
        for pin in pins { pin.close() }
        pins.removeAll()
        refresh()
    }
    func applicationWillTerminate(_ notification: Notification) { shortcut.stop(); minimizeShortcut.stop(); stop() }
}

MainActor.assumeIsolated {
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(delegate) { app.run() }
}
