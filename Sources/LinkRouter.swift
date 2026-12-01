import AppKit

/// Links clicked in other apps, received when AeroDeck is the default browser.
/// Safari opens them on the focused AeroSpace workspace; other browsers just get them.
@MainActor
enum LinkRouter {
    static let safariBundleID = "com.apple.Safari"
    private static let probe = URL(string: "https://example.com")!
    /// One batch at a time, so two quick clicks don't open two windows.
    private static var queue: Task<Void, Never>?

    static var isDefaultBrowser: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// Installed apps that open web links, without AeroDeck itself.
    static func browsers() -> [(id: String, name: String)] {
        var seen = Set([Bundle.main.bundleIdentifier ?? ""])
        return NSWorkspace.shared.urlsForApplications(toOpen: probe).compactMap { url in
            guard let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return (id, FileManager.default.displayName(atPath: url.path))
        }.sorted { $0.name < $1.name }
    }

    /// macOS asks the user to confirm.
    static func makeDefault(_ app: URL, done: @escaping @Sendable (Error?) -> Void) {
        NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http", completion: done)
    }

    static func open(_ urls: [URL]) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            for url in urls { await route(url) }
        }
    }

    private static func route(_ url: URL) async {
        Prefs.registerDefaults()   // a link can be what launches AeroDeck
        let browser = Prefs.linkApp
        if browser == safariBundleID {
            let (code, out) = await Shell.aerospace(["list-workspaces", "--focused"])
            if code == 0 {
                Library.install()
                var env = Env.base()
                env["AERODECK_WORKSPACE"] = out.trimmed
                // The URL is an argument, never part of the script text.
                let (status, log) = await Shell.capture(
                    "/bin/bash", ["-c", "source \"$AERODECK_LIB\" || exit 1; ad_safari \"$1\"",
                                  "aerodeck", url.absoluteString], env: env)
                // 2: Safari opened it, only moving the window failed.
                if status == 0 || status == 2 { return }
                NSLog("AeroDeck couldn't route a link: %@", log)
            }
        }
        // Never lose a link: hand it to the browser as it is.
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser)
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: safariBundleID) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("AeroDeck couldn't open a link: %@", error.localizedDescription) }
        }
    }
}
