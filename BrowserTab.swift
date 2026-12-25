import AppKit

// Let the browser move the actual tab, keeping the page and its session intact.
@MainActor
struct BrowserTab {
    let pid: pid_t
    let window: CGWindowID
    let previous: AXUIElement?

    enum Problem: LocalizedError {
        case browser, access, menu, changed, selection
        var errorDescription: String? {
            switch self {
            case .browser: return "Bring Chrome or Safari to the front and try Pin Browser Tab again."
            case .access: return "Enable Pinlight in System Settings → Privacy & Security → Accessibility."
            case .menu: return "Drag the tab into its own window, then use Select Area inside that window. Leave it open and switch tabs in your other window."
            case .changed: return "The browser window changed. If the tab moved, use Select Area inside its new window."
            case .selection: return "Keep the box inside the detached tab’s window. Use Select Area to try again."
            }
        }
    }
    static func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result as? T
    }
    static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) ?? []
    }
    static func command(_ app: AXUIElement) -> AXUIElement? {
        guard let bar: AXUIElement = attribute(app, kAXMenuBarAttribute) else { return nil }
        for root in children(bar) {
            let title: String = attribute(root,kAXTitleAttribute) ?? ""
            guard ["Tab","Window"].contains(title) else { continue }
            for menu in children(root) {
                for item in children(menu) {
                    let label: String = attribute(item,kAXTitleAttribute) ?? ""
                    if label == "Move Tab to New Window" || label == "Move Tab to a New Window" { return item }
                }
            }
        }
        return nil
    }
    static func windows(_ pid: pid_t) -> [CGWindowID] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],0) as? [[String:Any]] ?? []
        return list.compactMap { info in
            guard info[kCGWindowOwnerPID as String] as? Int32 == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation:bounds as CFDictionary),
                  frame.width > 120, frame.height > 100 else {return nil}
            return info[kCGWindowNumber as String] as? CGWindowID
        }
    }
    static func detach(_ app: NSRunningApplication?) async throws -> BrowserTab {
        guard let app, app.isActive,
              ["com.google.Chrome","com.apple.Safari"].contains(app.bundleIdentifier ?? "") else {throw Problem.browser}
        guard AXIsProcessTrusted() else {throw Problem.access}
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,1)
        let before = windows(pid)
        guard let old = before.first, let action = command(root),
              let enabled: Bool = attribute(action,kAXEnabledAttribute) else {throw Problem.menu}
        guard enabled else {throw Problem.menu}
        let previous: AXUIElement? = attribute(root,kAXFocusedWindowAttribute)
        guard app.isActive, windows(pid).first == old,
              AXUIElementPerformAction(action,kAXPressAction as CFString) == .success else {throw Problem.menu}
        for _ in 0..<35 {
            try await Task.sleep(for:.milliseconds(90))
            guard app.isActive else {throw Problem.changed}
            if let front = windows(pid).first, !before.contains(front) {
                try await Task.sleep(for:.milliseconds(260))
                guard app.isActive, windows(pid).first == front else {throw Problem.changed}
                return BrowserTab(pid:pid,window:front,previous:previous)
            }
        }
        throw Problem.changed
    }
    func returnToPreviousWindow() {
        guard let previous, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              Self.windows(pid).first == window else {return}
        AXUIElementPerformAction(previous,kAXRaiseAction as CFString)
    }
}
