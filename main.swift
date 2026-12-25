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
    private var stage: WindowStage?
    private var preparing = false
    private var restoring: Task<Void,Never>?
    private var terminating = false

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
    @objc private func showSource() {
        guard let stage else {preview?.reveal();return}
        let source = stage.target
        stop()
        let task = restoring
        Task { await task?.value; source.reveal() }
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
        if preparing { add("Preparing live window…") }
        add("Select Area…", #selector(selectArea))
        add("Pin Browser Tab in New Window…", #selector(pinTab))
        menu.items.last?.toolTip = "Option-click Pinlight with a Chrome or Safari tab open. Moves the tab to its own window."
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

        Click inside your preview to interact, then type in the field you clicked. Scroll normally. Escape releases keyboard focus.

        Drag the dotted handle or Option-drag anywhere to move. Double-click the handle to zoom. Drag a corner or edge to resize.

        Pinlight keeps the selected window on a temporary display. Close the preview to restore the original window. The screen may shift briefly. If moving the window isn’t supported, Pinlight keeps using the original desktop.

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
        guard !preparing, !detaching, restoring == nil, screenReady() else {return}
        if stage != nil {
            stop()
            let task = restoring
            Task { await task?.value; if !terminating {select(nil)} }
        } else {select(nil)}
    }
    @objc private func pinTab() {
        guard !preparing, !detaching, restoring == nil, screenReady() else {return}
        if stage != nil { stop(); let task = restoring; Task { await task?.value; self.pinTab() }; return }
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
            self.preparing = true
            Task {
                defer { self.preparing = false }
                await self.open(region, token, tab)
            }
        }
    }
    private func open(_ region: Region, _ token: Int, _ tab: BrowserTab?) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly:true)
            guard generation == token else { return }
            let (originalFilter,crop,area,name,target) = try region.source(content)
            if let tab, target?.id != tab.window || target?.pid != tab.pid {
                throw BrowserTab.Problem.selection
            }
            guard let target else {
                alert("Select inside one window", "Draw a box within a single app window so Pinlight knows where to send your clicks and typing.")
                return
            }
            var filter = originalFilter
            if let parking = WindowStage(target) {
                stage = parking
                let ready = await parking.start()
                guard generation == token else {return}
                if ready {
                    let updated = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
                    guard generation == token else {return}
                    guard let live = updated.windows.first(where: {
                        $0.windowID == target.id && $0.owningApplication?.processID == target.pid
                    }) else {throw CaptureError.display}
                    filter = SCContentFilter(desktopIndependentWindow:live)
                } else {
                    await parking.restore()
                    guard generation == token else {return}
                    stage = nil
                }
            }
            guard let screen = NSScreen.screens.first(where:{$0.frame == region.screen.frame}) ?? NSScreen.screens.first else {
                throw CaptureError.display
            }
            let panel = Preview(screen:screen, selection:region.box,
                onClose:{ [weak self] in self?.stop() },
                onReselect:{ [weak self] in self?.selectArea() })
            panel.setCrop(crop)
            panel.setTarget(target)
            panel.onReveal = { [weak self] in self?.showSource() }
            let session = Feed(panel.video) { [weak self] error in
                guard let self, self.generation == token else { return }
                self.stop()
            }
            panel.watch { [weak session] in session?.receivingFrames == true }
            panel.onReturn = { [weak session] in session?.refresh(force:true) }
            preview = panel
            feed = session
            label = (tab == nil ? name : name + " tab") + (stage == nil ? " · Original desktop" : " · All desktops")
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
    @objc private func stop() {
        generation += 1
        preview?.dismiss()
        preview = nil
        feed?.stop()
        feed = nil
        if let current = stage {
            stage = nil
            restoring = Task {
                await current.restore()
                self.restoring = nil
            }
        }
        label = ""
        refresh()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        terminating = true
        stop()
        guard let restoring else {return .terminateNow}
        Task { await restoring.value; sender.reply(toApplicationShouldTerminate:true) }
        return .terminateLater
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
