import AppKit

// Only store app identifiers and display names. Resolve the actual installation
// again before launch, including saved Electron apps that are currently closed.
struct LivePreferences {
    let defaults: UserDefaults
    private let key = "KeepLiveApps"
    var saved: [String: String] { defaults.dictionary(forKey: key) as? [String: String] ?? [:] }

    func set(_ enabled: Bool, id: String, name: String) {
        var entries = saved
        entries[id] = enabled ? name : nil
        defaults.set(entries, forKey: key)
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

    static func choices(saved: Set<String>) -> [LiveApp] {
        var choices = [String: LiveApp]()
        // Running apps cover Electron installations with custom bundle identifiers.
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let url = app.bundleURL, let item = LiveApp(url) { choices[item.id] = item }
        }
        for id in browsers.union(saved).union(["com.openai.codex", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.microsoft.VSCode"]) where choices[id] == nil {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
               let item = LiveApp(url), item.id == id { choices[id] = item }
        }
        return choices.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var running: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
    }

    var browser: Bool { Self.browsers.contains(id) }
    func configuration(restore: Bool, keepLive: Bool) -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        if keepLive { config.arguments = ["--disable-backgrounding-occluded-windows"] }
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
                  running.first == previous, !previous.isTerminated else { throw Problem.changed }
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
