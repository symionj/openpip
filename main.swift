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
    private var fixed = false
    private var paused = false
    private var generation = 0
    private var detaching = false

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
        guard !paused else {return}
        feed?.refresh()
    }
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
        if feed != nil {
            add(paused ? "Resume Preview" : "Pause Preview", #selector(togglePause))
            if !paused { add("Refresh Preview", #selector(refreshPreview)) }
            add("Close Preview", #selector(stop))
        }
        menu.addItem(.separator())
        add("Follow Source Window", #selector(toggleMode), !fixed)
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

    @objc private func toggleMode() { fixed.toggle() }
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
        Click the menu bar icon and drag a box. Press Esc to cancel.

        To keep a page live, Option-click Pinlight with a Chrome or Safari tab open. Draw inside the new window. Leave that window open and use your other tabs in the original window.

        Drag to move. Pull an edge or corner to resize. Double-click to enlarge or restore.

        For one window, click the pointer button to control it. Click or scroll inside the preview. Hold Option and drag to move it. Some apps ignore background input. Turn control off to go back to viewing.

        With Follow Source Window on, select inside one window to keep watching it behind other apps. Leave that window open. Turn this off before selecting to watch a fixed spot on the screen.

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
            let region = Region(screen:screen, box:box, fixed:tab == nil && self.fixed)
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
            let panel = Preview(screen:region.screen, selection:region.box,
                onClose:{ [weak self] in self?.stop() },
                onPause:{ [weak self] value in self?.pause(value) },
                onReselect:{ [weak self] in self?.selectArea() })
            panel.setCrop(crop)
            panel.setTarget(target)
            let session = Feed(panel.video) { [weak self] error in
                guard let self, self.generation == token else { return }
                self.stop()
            }
            preview = panel
            feed = session
            label = tab == nil ? name : name + " tab"
            refresh()
            try await session.start(filter, area:area)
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
    private func pause(_ value: Bool) {
        paused = value
        feed?.pause(value)
        preview?.setPaused(value)
        if !value { feed?.refresh() }
    }
    @objc private func togglePause() { pause(!paused) }
    @objc private func stop() {
        generation += 1
        preview?.dismiss()
        preview = nil
        feed?.stop()
        feed = nil
        label = ""
        paused = false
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
