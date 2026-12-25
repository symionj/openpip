import AppKit
import ScreenCaptureKit
import ServiceManagement

@MainActor
final class Pinlight: NSObject, NSApplicationDelegate {
    private var icon: NSStatusItem!
    private let picker = Picker()
    private var preview: Preview?
    private var feed: Feed?
    private var label = ""
    private var generation = 0
    private var detaching = false
    private var source: WindowTarget?
    private var launching = false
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
        refresh()
        if CommandLine.arguments.contains("--check-access") {
            print("Screen:",CGPreflightScreenCaptureAccess(),"Control:",AXIsProcessTrusted())
            fflush(stdout)
        }
    }

    private let styles = ["Focus", "Layers", "Orbit", "Spark", "Pin", "Live", "Original"]
    private var chosen: String { UserDefaults.standard.string(forKey: "MenuIcon") ?? "Focus" }

    private func art(_ name: String) -> NSImage? {
        let fallback = NSImage(systemSymbolName: feed == nil ? "pip" : "pip.fill", accessibilityDescription: "Pinlight")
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
        icon.button?.toolTip = "Pinlight • Click to select • Option-click to pin a browser tab • Right-click for options"
    }

    @objc private func click() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            options()
        } else if event?.modifierFlags.contains(.option) == true { pinTab() }
        else { selectArea() }
    }
    @objc private func workspaceChanged() {
        feed?.refresh()
    }
    @objc private func showSource() { preview?.reveal() }
    @objc private func refreshPreview() { feed?.refresh(force:true) }
    private func options() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector? = nil, _ checked: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
        }
        add(label.isEmpty ? "Pinlight" : "Pinlight · " + label)
        if !CGPreflightScreenCaptureAccess() {
            add("Screen Recording Settings…", #selector(openPrivacy))
        }
        add("Select Area…", #selector(selectArea))
        add("Pin Browser Tab in New Window…", #selector(pinTab))
        menu.items.last?.toolTip = "Option-click Pinlight with a Chrome or Safari tab open. Moves the tab to its own window."
        let apps = NSMenu()
        for item in LiveApp.choices() {
            let active = prepared[item.id]?.isTerminated == false
            let title = active ? "\(item.name) · Started" : "\(item.name)…"
            let entry = apps.addItem(withTitle: title, action: #selector(prepareApp(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = item.url
            entry.image = NSWorkspace.shared.icon(forFile: item.url.path)
            entry.image?.size = NSSize(width: 16, height: 16)
            entry.toolTip = item.url.path
            entry.state = active ? .on : .off
        }
        if !apps.items.isEmpty {
            add("Keep Apps Live Across Desktops")
            menu.items.last?.submenu = apps
        }
        if feed != nil {
            add("Show Source Window", #selector(showSource))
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
        add("Open at Login", #selector(login), SMAppService.mainApp.status == .enabled)
        add("How to Use Pinlight", #selector(help))
        menu.addItem(.separator())
        add("Quit Pinlight", #selector(quit))
        if let button = icon.button {
            menu.popUp(positioning:nil, at:NSPoint(x:0,y:button.bounds.maxY+4), in:button)
        }
    }

    @objc private func prepareApp(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL, let item = LiveApp(url) else { return }
        prepare(item)
    }

    private func prepare(_ item: LiveApp, from target: WindowTarget? = nil) {
        guard !launching else { return }
        let running = item.running
        if let target, running.first?.processIdentifier != target.pid || target.frame() == nil { return }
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
        var message = "This lets the app keep drawing on another desktop until you quit it. It can use more battery."
        if current != nil {
            message += "\n\nSave your work first. All \(item.name) windows will close."
            if item.browser { message += " Pinlight will request tab restore. Private tabs and unsaved forms can be lost." }
        }
        message += "\n\nOnce the app opens, select the area to pin."
        prompt.informativeText = message
        prompt.addButton(withTitle: "Cancel")
        prompt.addButton(withTitle: "\(action) \(item.name)")
        if target != nil { prompt.addButton(withTitle: "Show Source") }
        NSApp.activate(ignoringOtherApps: true)
        let choice = prompt.runModal()
        if choice == .alertThirdButtonReturn { target?.reveal(); return }
        guard choice == .alertSecondButtonReturn else { return }
        launching = true
        Task {
            defer { launching = false }
            do {
                prepared[item.id] = try await item.start(restarting: current)
                if let current, source?.pid == current.processIdentifier { stop() }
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
        alert("Pinlight", """
        Click the menu bar icon and drag a box. Pinlight leaves your window in place. Press Esc to cancel.

        For Chrome and supported desktop apps, right-click Pinlight → Keep Apps Live Across Desktops. Choose the app and confirm the launch before pinning. Repeat after quitting that app.

        To switch tabs too, Option-click Pinlight with a Chrome or Safari tab open. Draw inside the new window. Leave that tab selected there and use your other tabs in the original window.

        Your preview starts live and view-only. Hover over it and click the pointer at the top to turn on clicks, scrolling and typing. Click it again to keep watching without sending input.

        Drag anywhere to move while watching. When the pointer is green, use the dotted handle to move or double-click it to zoom. Drag a corner to resize. Escape releases the keyboard.

        Keep the source open. If another desktop stops supplying frames, click Show Source Window to return to it. Some apps block background input.

        Your preview stays on this Mac. Pinlight saves no video and captures no audio.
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
        guard !detaching, screenReady() else {return}
        select(nil)
    }
    @objc private func pinTab() {
        guard !detaching, screenReady() else {return}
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
        preview?.hide()
        picker.start { [weak self] screen, box in
            guard let self else { return }
            guard let screen else { self.preview?.show(); return }
            self.stop()
            let token = self.generation
            let region = Region(screen:screen, box:box, fixed:false)
            Task { await self.open(region, token, tab) }
        }
    }
    private func open(_ region: Region, _ token: Int, _ tab: BrowserTab?) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly:true)
            guard generation == token else { return }
            let (filter,crop,area,name,target) = try region.source(content)
            if let tab, target?.id != tab.window || target?.pid != tab.pid {
                throw BrowserTab.Problem.selection
            }
            guard target != nil else {
                alert("Select inside one window", "Draw a box within a single app window so Pinlight knows where to send your clicks and typing.")
                return
            }
            let panel = Preview(screen:region.screen, selection:region.box,
                onClose:{ [weak self] in self?.stop() },
                onReselect:{ [weak self] in self?.selectArea() })
            panel.setCrop(crop)
            panel.setTarget(target)
            source = target
            if let target, let url = NSRunningApplication(processIdentifier:target.pid)?.bundleURL,
               let item = LiveApp(url), prepared[item.id]?.processIdentifier != target.pid {
                panel.onSetup = { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.prepare(item, from: target)
                }
            }
            let session = Feed(panel) { [weak self] error in
                guard let self, self.generation == token else { return }
                self.stop()
            }
            panel.watch { [weak session] in session?.receivingFrames == true }
            panel.onReturn = { [weak session] in session?.refresh(force:true) }
            preview = panel
            feed = session
            label = tab == nil ? name : name + " tab"
            refresh()
            try await session.start(filter, area:area)
            // Avoid flashing a black rectangle while the first frame arrives.
            for _ in 0..<40 {
                guard generation == token else {return}
                if session.receivingFrames {break}
                try await Task.sleep(for:.milliseconds(15))
            }
            if generation == token {
                panel.show()
                tab?.returnToPreviousWindow()
            }
        } catch {
            guard generation == token else { return }
            stop()
            alert("Couldn’t start the preview", error.localizedDescription, settings: !CGPreflightScreenCaptureAccess())
        }
    }
    @objc private func stop() {
        generation += 1
        preview?.dismiss()
        preview = nil
        feed?.stop()
        feed = nil
        source = nil
        label = ""
        refresh()
    }
    func applicationWillTerminate(_ notification: Notification) { stop() }
}

MainActor.assumeIsolated {
let app = NSApplication.shared
let delegate = Pinlight()
app.delegate = delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(delegate) { app.run() }
}
