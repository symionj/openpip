import AppKit

struct LivePreferences {
    let defaults: UserDefaults
    var enabled: Bool {
        get { defaults.object(forKey: "KeepLiveEnabled") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "KeepLiveEnabled") }
    }
}

/// Chromium decides whether to paint hidden windows when the app launches.
/// Only a user-requested launch gets these arguments. Never edit an app bundle,
/// read a browser profile, or alter global preferences.
@MainActor
struct LiveApp {
    let url: URL
    let id: String
    let name: String
    private static let browsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev",
        "com.google.Chrome.canary", "org.chromium.Chromium", "com.brave.Browser",
        "com.microsoft.edgemac", "com.vivaldi.Vivaldi"
    ]

    init?(_ url: URL) {
        guard url.isFileURL, url.pathExtension == "app", let bundle = Bundle(url: url),
              let identifier = bundle.bundleIdentifier, identifier != Bundle.main.bundleIdentifier,
              Self.browsers.contains(identifier) ||
                bundle.object(forInfoDictionaryKey: "ChromiumBaseVersion") != nil ||
                bundle.object(forInfoDictionaryKey: "ElectronAsarIntegrity") != nil ||
                FileManager.default.fileExists(atPath: url.appendingPathComponent(
                    "Contents/Frameworks/Electron Framework.framework").path) else { return nil }
        self.url = url
        id = identifier
        name = url.deletingPathExtension().lastPathComponent
    }

    static func choices() -> [LiveApp] {
        var choices = [String: LiveApp]()
        // Include closed apps in both Applications folders, including menu bar
        // apps. Prefer the running copy when multiple installations exist.
        for folder in FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask]) {
            let apps = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                    options: .skipsHiddenFiles)
            for url in apps ?? [] where url.pathExtension == "app" {
                if let item = LiveApp(url) { choices[item.id] = item }
            }
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited && app.bundleURL?.path.contains(".app/Contents/") == false {
            if let url = app.bundleURL, let item = LiveApp(url) { choices[item.id] = item }
        }
        for id in browsers.union(["com.openai.codex", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.microsoft.VSCode"]) where choices[id] == nil {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
               let item = LiveApp(url), item.id == id { choices[id] = item }
        }
        return choices.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var running: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
    }

    static let flag = "--disable-backgrounding-occluded-windows"

    // Read only the argument count and argv, never the environment. Do not
    // retain command lines, which can contain private paths and URLs.
    static func mode(pid: pid_t) -> Bool? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var length = 0
        guard sysctl(&mib, 3, nil, &length, nil, 0) == 0, length > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 3, &bytes, &length, nil, 0) == 0, length > 4 else { return nil }
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard count > 0, let end = bytes[4..<length].firstIndex(of: 0) else { return nil }
        var args = bytes[end..<length].drop(while: { $0 == 0 })
        var enabled = false
        for _ in 0..<count {
            guard let next = args.firstIndex(of: 0) else { return nil }
            let arg = args[..<next]
            // A normal restart would lose the custom profile or app window.
            if arg.starts(with: "--user-data-dir".utf8) || arg.starts(with: "--app=".utf8)
                || arg.starts(with: "--app-id=".utf8) || arg.elementsEqual("--incognito".utf8) { return nil }
            if arg.elementsEqual(flag.utf8) { enabled = true }
            args = args[(next + 1)...]
        }
        return enabled
    }

    struct Restart {
        let app: LiveApp
        let process: NSRunningApplication
    }

    struct Plan {
        var restarts: [Restart] = []
        var skipped: [String] = []
    }

    static func plan(enabled: Bool) -> Plan {
        var result = Plan()
        for item in choices() {
            let copies = item.running
            guard let process = copies.first else { continue }
            guard copies.count == 1, process.bundleURL == item.url,
                  let current = mode(pid: process.processIdentifier) else {
                result.skipped.append(item.name)
                continue
            }
            if current != enabled { result.restarts.append(Restart(app: item, process: process)) }
        }
        return result
    }

    var browser: Bool { Self.browsers.contains(id) }
    func configuration(restore: Bool, keepLive: Bool) -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        if keepLive { config.arguments = [Self.flag] }
        if browser && restore { config.arguments.append("--restore-last-session") }
        return config
    }

    enum Problem: LocalizedError {
        case changed, stayedOpen, multiple
        var errorDescription: String? {
            switch self {
            case .changed: return "The app changed while Pinlight was waiting. Try again from the menu."
            case .stayedOpen: return "The app is still running. Save your work and quit it normally, then start it from Pinlight."
            case .multiple: return "More than one copy is running. Quit them normally, then start the app from Pinlight."
            }
        }
    }

    /// Call only after confirming the exact app and, for a restart, the process.
    func start(restarting previous: NSRunningApplication?, keepLive: Bool) async throws -> NSRunningApplication {
        if let previous {
            guard running.count == 1, previous.bundleIdentifier == id, previous.bundleURL == url,
                  running.first == previous, !previous.isTerminated, LiveApp(url)?.id == id,
                  Self.mode(pid: previous.processIdentifier) == !keepLive else { throw Problem.changed }
            guard previous.terminate() else { throw Problem.stayedOpen }
            for _ in 0..<150 {
                if previous.isTerminated && running.isEmpty { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard previous.isTerminated else { throw Problem.stayedOpen }
        }
        try Task.checkCancellation()
        guard running.isEmpty, LiveApp(url)?.id == id else { throw Problem.changed }
        return try await NSWorkspace.shared.openApplication(at: url, configuration: configuration(restore: previous != nil, keepLive: keepLive))
    }
}
