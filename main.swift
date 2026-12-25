import AppKit
import ScreenCaptureKit
import ServiceManagement

@MainActor
final class Pinlight: NSObject, NSApplicationDelegate {
    private var icon: NSStatusItem!
    private let picker = Picker()
    private let shortcut = AreaShortcut()
    private var pin: PinSession?
    private var pending: PinSession?
    private var generation = 0
    private var detaching = false
    private var launching = false
    private var checkingPicture = false
    private let livePreferences = LivePreferences(defaults: .standard)
    private var prepared = [String: NSRunningApplication]()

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
                alert("⌘⇧4 is in use", "Check Keyboard → Keyboard Shortcuts → Screenshots in System Settings, or free the shortcut in another app. You can still click Pinlight to select an area.")
                return
            }
        }
        UserDefaults.standard.set(!shortcut.registered, forKey:"ShortcutDisabled")
        refresh()
    }

    private let styles = ["Focus", "Layers", "Orbit", "Spark", "Pin", "Live", "Original"]
    private var chosen: String { UserDefaults.standard.string(forKey: "MenuIcon") ?? "Focus" }

    private func art(_ name: String) -> NSImage? {
        let fallback = NSImage(systemSymbolName: pin == nil ? "pip" : "pip.fill", accessibilityDescription: "Pinlight")
        guard name != "Original", let url = Bundle.main.url(forResource: name + "@2x", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return fallback }
        image.size = NSSize(width:18,height:18)
        image.isTemplate = true
        image.accessibilityDescription = "Pinlight"
        return image
    }

    @objc private func choose(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.title, forKey:"MenuIcon")
        refresh()
    }

    private func refresh() {
        icon.button?.image = art(chosen)
        let key = shortcut.registered ? " or press ⌘⇧4" : ""
        icon.button?.toolTip = "Pinlight • Click" + key + " to select • Right-click for options"
    }

    @objc private func click() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            options()
        } else if event?.modifierFlags.contains(.option) == true { pinTab() }
        else { selectArea() }
    }
    @objc private func workspaceChanged() {
        pin?.refresh()
    }
    @objc private func refreshPreview() { pin?.refresh(force:true) }
    private func options() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector? = nil, _ checked: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
        }
        add(pin.map { "Pinlight · " + $0.name } ?? "Pinlight")
        if !CGPreflightScreenCaptureAccess() {
            add("Screen Recording Settings…", #selector(openPrivacy))
        }
        add("Select Area…", #selector(selectArea))
        if shortcut.registered {
            menu.items.last?.keyEquivalent = "4"
            menu.items.last?.keyEquivalentModifierMask = [.command, .shift]
        }
        add("Pin Browser Tab in New Window…", #selector(pinTab))
        menu.items.last?.toolTip = "Option-click Pinlight with a Chrome or Safari tab open. Moves the tab to its own window."
        let apps = NSMenu()
        let saved = livePreferences.saved
        let choices = LiveApp.choices(saved: Set(saved.keys))
        for item in choices {
            let enabled = saved[item.id] != nil
            let active = prepared[item.id]?.isTerminated == false
            if enabled && !active && item.running.isEmpty {
                add("Open \(item.name) with Keep Live", #selector(openSaved(_:)))
                menu.items.last?.representedObject = item.url
            }
            let entry = apps.addItem(withTitle: item.name, action: nil, keyEquivalent: "")
            entry.image = NSWorkspace.shared.icon(forFile: item.url.path)
            entry.image?.size = NSSize(width: 16, height: 16)
            entry.toolTip = item.url.path
            entry.state = enabled ? .on : .off
            let actions = NSMenu()
            entry.submenu = actions
            func command(_ title: String, _ action: Selector) -> NSMenuItem {
                let command = actions.addItem(withTitle: title, action: action, keyEquivalent: "")
                command.target = self
                command.representedObject = item.url
                return command
            }
            let remember = command("Remember for This App", #selector(rememberLive(_:)))
            remember.state = enabled ? .on : .off
            remember.toolTip = "Use Keep Live when you open this app from Pinlight. May use more battery."
            actions.addItem(.separator())
            if active {
                actions.addItem(withTitle: "Started with Keep Live", action: nil, keyEquivalent: "")
                if !enabled {
                    actions.addItem(withTitle: "Ends when you quit \(item.name)", action: nil, keyEquivalent: "")
                }
            } else {
                let closed = item.running.isEmpty
                let verb = closed ? "Open" : "Restart"
                if closed && !enabled {
                    _ = command("Open Normally", #selector(openNormally(_:)))
                }
                let title = enabled ? "\(verb) with Keep Live…" : "\(verb) with Keep Live Once…"
                _ = command(title, #selector(prepareApp(_:)))
            }
        }
        for (id, name) in saved where !choices.contains(where: { $0.id == id }) {
            let forget = apps.addItem(withTitle: "Forget \(name) (Unavailable)", action: #selector(forgetLive(_:)), keyEquivalent: "")
            forget.target = self
            forget.representedObject = id
        }
        if !apps.items.isEmpty {
            add("Keep Apps Live Across Desktops")
            menu.items.last?.submenu = apps
        }
        if pin != nil {
            if checkingPicture {
                add("Checking Picture…")
            } else {
                add("Check for Picture Changes", #selector(checkPicture))
            }
            add("Refresh Preview", #selector(refreshPreview))
            add("Close Preview", #selector(stop))
        }
        menu.addItem(.separator())
        let icons = NSMenu()
        for name in styles {
            let item = icons.addItem(withTitle:name, action:#selector(choose(_:)), keyEquivalent:"")
            item.target = self
            item.image = art(name)
            item.state = name == chosen ? .on : .off
        }
        menu.addItem(withTitle:"Menu Bar Icon", action:nil, keyEquivalent:"").submenu = icons
        let conflict = !shortcut.registered && !UserDefaults.standard.bool(forKey:"ShortcutDisabled")
        add(conflict ? "⌘⇧4 in use · Try again" : "Use ⌘⇧4 for Pinlight", #selector(toggleShortcut), shortcut.registered)
        menu.items.last?.toolTip = shortcut.registered
            ? "Turn off to return ⌘⇧4 to Mac screenshots."
            : "Use ⌘⇧4 for area selection while Pinlight is running."
        add("Open at Login", #selector(login), SMAppService.mainApp.status == .enabled)
        add("How to Use Pinlight", #selector(help))
        menu.addItem(.separator())
        add("Quit Pinlight", #selector(quit))
        if let button = icon.button {
            menu.popUp(positioning:nil, at:NSPoint(x:0,y:button.bounds.maxY+4), in:button)
        }
    }

    @objc private func checkPicture() {
        guard !checkingPicture, let session = pin else { return }
        checkingPicture = true
        Task {
            defer { checkingPicture = false }
            var samples = 0
            var pictures = Set<UInt64>()
            var away = true
            for _ in 0..<16 {
                try? await Task.sleep(for: .milliseconds(160))
                guard pin === session else { return }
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

    @objc private func openSaved(_ sender: NSMenuItem) {
        guard !launching, let url = sender.representedObject as? URL, let item = LiveApp(url),
              livePreferences.saved[item.id] != nil else { return }
        launch(item, current: nil, keepLive: true)
    }

    @objc private func forgetLive(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        livePreferences.set(false, id: id, name: "")
    }

    @objc private func rememberLive(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL, let item = LiveApp(url) else { return }
        let enabled = livePreferences.saved[item.id] == nil
        livePreferences.set(enabled, id: item.id, name: item.name)
        if enabled && prepared[item.id]?.isTerminated != false {
            prepare(item)
        }
    }

    @objc private func openNormally(_ sender: NSMenuItem) {
        guard !launching, let url = sender.representedObject as? URL, let item = LiveApp(url),
              livePreferences.saved[item.id] == nil else { return }
        launch(item, current: nil, keepLive: false)
    }

    @objc private func prepareApp(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL, let item = LiveApp(url) else { return }
        prepare(item)
    }

    private func prepare(_ item: LiveApp) {
        guard !launching else { return }
        let running = item.running
        if let active = prepared[item.id], !active.isTerminated {
            alert("\(item.name) started with background drawing", "Keep the window open and unminimized. For a browser tab, keep the tab selected in its own window. Protected video and some apps can still pause.")
            return
        }
        guard running.count <= 1 else {
            alert(item.name, LiveApp.Problem.multiple.localizedDescription)
            return
        }
        let current = running.first
        let action = current == nil ? "Open" : "Restart"
        let prompt = NSAlert()
        prompt.messageText = "\(action) \(item.name) for live previews?"
        let saved = livePreferences.saved[item.id] != nil
        var message = saved
            ? "Keep Live is saved for launches from Pinlight. Opening the app from the Dock is unchanged."
            : "Keep Live applies only until you quit this app."
        message += " It asks the app to keep drawing on other desktops and can use more battery."
        if current != nil {
            message += "\n\nSave your work first. All \(item.name) windows will close."
            if item.browser { message += " Pinlight will request tab restore. Private tabs and unsaved forms can be lost." }
        }
        message += "\n\nOnce the app opens, select the area to pin."
        prompt.informativeText = message
        prompt.addButton(withTitle: saved ? "Later" : "Cancel")
        prompt.addButton(withTitle: "\(action) \(item.name)")
        NSApp.activate(ignoringOtherApps: true)
        let choice = prompt.runModal()
        guard choice == .alertSecondButtonReturn else { return }
        launch(item, current: current, keepLive: true)
    }

    private func launch(_ item: LiveApp, current: NSRunningApplication?, keepLive: Bool) {
        launching = true
        Task {
            defer { launching = false }
            do {
                let opened = try await item.start(restarting: current, keepLive: keepLive)
                prepared[item.id] = keepLive ? opened : nil
                if let current, pin?.target.pid == current.processIdentifier { stop() }
            } catch {
                alert("Couldn’t start \(item.name)", error.localizedDescription)
            }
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
        \(shortcut.registered ? "Press ⌘⇧4 or click Pinlight." : "Click Pinlight in the menu bar.") Drag a box to pin an area. Esc cancels.

        Drag the preview to move it or a corner to resize. Click the pointer to interact.

        Switching desktops? Choose “Keep Apps Live Across Desktops” and an app. Select “Remember for This App” to add a shortcut when it’s closed. Launch it from Pinlight each time.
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
    private func select(_ tab: BrowserTab?) {
        guard !picker.isActive else { return }
        generation += 1
        let token = generation
        pending?.close()
        pending = nil
        pin?.panel.hide()
        picker.start { [weak self] screen, box in
            guard let self, token == self.generation else { return }
            guard let screen else { self.pin?.panel.show(); return }
            let region = Region(screen:screen, box:box, fixed:false)
            Task { await self.open(region, token, tab) }
        }
    }

    private func open(_ region: Region, _ token: Int, _ tab: BrowserTab?) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly:true)
            guard generation == token else { return }
            let (filter,crop,_,name,target) = try region.source(content)
            if let tab, target?.id != tab.window || target?.pid != tab.pid {
                throw BrowserTab.Problem.selection
            }
            guard let target else { throw CaptureError.window }
            let panel = Preview(screen:region.screen, selection:region.box,
                onClose:{ [weak self] in self?.stop() },
                onReselect:{ [weak self] in self?.selectArea() })
            panel.setCrop(crop)
            let candidate = PinSession(panel:panel, target:target, name:tab == nil ? name : name + " tab", filter:filter)
            pending = candidate
            candidate.onUserStop = { [weak self, weak candidate] in
                guard let self, let candidate, self.pin === candidate else { return }
                self.stop()
            }
            try await candidate.connect()
            guard generation == token, pending === candidate else { candidate.close(); return }
            guard candidate.feed != nil else { throw CaptureError.noPicture }
            pending = nil
            pin?.close()
            pin = candidate
            refresh()
            panel.show()
            tab?.returnToPreviousWindow()
        } catch {
            guard generation == token else { return }
            pending?.close()
            pending = nil
            pin?.panel.show()
            if error is CancellationError { return }
            alert("Couldn’t pin that area", error.localizedDescription, settings: !CGPreflightScreenCaptureAccess())
        }
    }
    @objc private func stop() {
        generation += 1
        picker.cancel()
        pending?.close()
        pending = nil
        pin?.close()
        pin = nil
        refresh()
    }
    func applicationWillTerminate(_ notification: Notification) { shortcut.stop(); stop() }
}

MainActor.assumeIsolated {
let app = NSApplication.shared
let delegate = Pinlight()
app.delegate = delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(delegate) { app.run() }
}
