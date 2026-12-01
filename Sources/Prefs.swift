import Foundation

/// All persisted settings live in UserDefaults (domain: dev.aerodeck.AeroDeck).
/// Views bind to them with @AppStorage using the same keys and defaults.
enum Prefs {
    enum Key {
        static let appearance = "appearance"            // system | light | dark
        static let showDockIcon = "showDockIcon"
        static let showMenuBar = "showMenuBar"
        static let workspacesFolder = "workspacesFolder"
        static let launcherHotkey = "launcherHotkey"
        static let ghosttyHotkey = "ghosttyHotkey"
        static let safariHotkey = "safariHotkey"
        static let obsidianHotkey = "obsidianHotkey"
        static let closeHotkey = "closeHotkey"
        static let aerospacePath = "aerospacePath"
        static let ghosttyApp = "ghosttyApp"
        static let extraPath = "extraPath"
        static let lastSelection = "lastSelection"
        static let seeded = "seeded"
        static let showLog = "showLog"
        static let compactWorkspaces = "compactWorkspaces"
        static let linkApp = "linkApp"
        static let agentStatus = "agentStatus"
        static let focusBorder = "focusBorder"
        static let focusBorderColor = "focusBorderColor"
        static let focusBorderWidth = "focusBorderWidth"
    }

    enum Default {
        static let appearance = "system"
        static let showDockIcon = true
        static let showMenuBar = true
        static let workspacesFolder = "~/.config/aerodeck/workspaces"
        static let launcherHotkey = "ctrl+opt+space"
        static let ghosttyHotkey = "ctrl+opt+return"
        static let safariHotkey = "ctrl+opt+b"
        static let obsidianHotkey = "ctrl+opt+o"
        static let closeHotkey = "ctrl+opt+w"
        static let aerospacePath = ""
        static let ghosttyApp = "Ghostty"
        static let extraPath = ""
        static let compactWorkspaces = false
        static let linkApp = "com.apple.Safari"
        static let agentStatus = true
        static let focusBorder = false
        static let focusBorderColor = "#cba6f7"
        static let focusBorderWidth = 3.0
    }

    static var d: UserDefaults { .standard }

    static func registerDefaults() {
        d.register(defaults: [
            Key.appearance: Default.appearance,
            Key.showDockIcon: Default.showDockIcon,
            Key.showMenuBar: Default.showMenuBar,
            Key.workspacesFolder: Default.workspacesFolder,
            Key.launcherHotkey: Default.launcherHotkey,
            Key.ghosttyHotkey: Default.ghosttyHotkey,
            Key.safariHotkey: Default.safariHotkey,
            Key.obsidianHotkey: Default.obsidianHotkey,
            Key.closeHotkey: Default.closeHotkey,
            Key.aerospacePath: Default.aerospacePath,
            Key.ghosttyApp: Default.ghosttyApp,
            Key.extraPath: Default.extraPath,
            Key.showLog: true,
            Key.compactWorkspaces: Default.compactWorkspaces,
            Key.linkApp: Default.linkApp,
            Key.agentStatus: Default.agentStatus,
            Key.focusBorder: Default.focusBorder,
            Key.focusBorderColor: Default.focusBorderColor,
            Key.focusBorderWidth: Default.focusBorderWidth,
        ])
    }

    static var appearance: String { d.string(forKey: Key.appearance) ?? Default.appearance }
    static var showDockIcon: Bool { d.bool(forKey: Key.showDockIcon) }
    static var workspacesFolder: String { d.string(forKey: Key.workspacesFolder) ?? Default.workspacesFolder }
    static var workspacesFolderURL: URL {
        URL(fileURLWithPath: workspacesFolder.expandingTilde, isDirectory: true)
    }
    static var launcherHotkey: String { d.string(forKey: Key.launcherHotkey) ?? "" }
    static var ghosttyHotkey: String { d.string(forKey: Key.ghosttyHotkey) ?? "" }
    static var safariHotkey: String { d.string(forKey: Key.safariHotkey) ?? "" }
    static var obsidianHotkey: String { d.string(forKey: Key.obsidianHotkey) ?? "" }
    static var closeHotkey: String { d.string(forKey: Key.closeHotkey) ?? "" }
    static var aerospacePath: String { d.string(forKey: Key.aerospacePath) ?? "" }
    static var ghosttyApp: String { d.string(forKey: Key.ghosttyApp) ?? Default.ghosttyApp }
    static var extraPath: String { d.string(forKey: Key.extraPath) ?? "" }
    static var agentStatus: Bool { d.bool(forKey: Key.agentStatus) }
    static var showMenuBar: Bool { d.bool(forKey: Key.showMenuBar) }
    static var compactWorkspaces: Bool { d.bool(forKey: Key.compactWorkspaces) }
    static var linkApp: String { d.string(forKey: Key.linkApp) ?? Default.linkApp }
    static var focusBorder: Bool { d.bool(forKey: Key.focusBorder) }
    static var focusBorderColor: String { d.string(forKey: Key.focusBorderColor) ?? Default.focusBorderColor }
    static var focusBorderWidth: Double { d.double(forKey: Key.focusBorderWidth) }
}

extension String {
    var expandingTilde: String { (self as NSString).expandingTildeInPath }
    var abbreviatingTilde: String { (self as NSString).abbreviatingWithTildeInPath }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Environment handed to every child process (scripts, aerospace calls).
enum Env {
    static var home: String { NSHomeDirectory() }

    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("AeroDeck", isDirectory: true)
    }

    static var libURL: URL { supportDir.appendingPathComponent("lib.sh") }

    /// GUI apps get a minimal PATH; add the usual Homebrew / user locations.
    static var path: String {
        var parts: [String] = Prefs.extraPath
            .split(separator: ":").map { String($0).trimmed.expandingTilde }.filter { !$0.isEmpty }
        parts += [
            "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin",
            home + "/.homebrew/bin", home + "/.local/bin", home + "/.cargo/bin",
            home + "/.npm-global/bin", home + "/bin",
            "/Applications/Tailscale.app/Contents/MacOS",
        ]
        let inherited = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        parts += inherited.split(separator: ":").map(String.init)
        for p in ["/usr/bin", "/bin", "/usr/sbin", "/sbin"] where !parts.contains(p) { parts.append(p) }
        var seen = Set<String>()
        return parts.filter { seen.insert($0).inserted }.joined(separator: ":")
    }

    static var aerospacePath: String {
        let custom = Prefs.aerospacePath.trimmed
        if !custom.isEmpty { return custom.expandingTilde }
        let candidates = ["/opt/homebrew/bin/aerospace", "/usr/local/bin/aerospace",
                          home + "/.homebrew/bin/aerospace", home + "/.local/bin/aerospace"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "aerospace"
    }

    static let sessionVariables = ["HERDR_", "CLAUDECODE", "CLAUDE_CODE_", "CLAUDE_PID", "CLAUDE_EFFORT", "AI_AGENT"]

    static func base() -> [String: String] {
        // If AeroDeck was started from a terminal, don't pass that session on:
        // herdr, for one, refuses to start when it thinks it is already inside herdr.
        var env = ProcessInfo.processInfo.environment.filter { name, _ in
            !sessionVariables.contains { name.hasPrefix($0) }
        }
        env["PATH"] = path
        env["AERODECK_AEROSPACE"] = aerospacePath
        env["AERODECK_LIB"] = libURL.path
        env["AERODECK_GHOSTTY_APP"] = Prefs.ghosttyApp
        env["AERODECK_LINK_APP"] = Prefs.linkApp
        if env["SHELL"] == nil { env["SHELL"] = "/bin/zsh" }
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env
    }

    static func forWorkspace(_ ws: Workspace) -> [String: String] {
        var env = base()
        env["AERODECK_NAME"] = ws.name
        env["AERODECK_WORKSPACE"] = ws.aerospaceWorkspace
        env["AERODECK_DIR"] = ws.directory.isEmpty ? home : ws.expandedDirectory
        env["AERODECK_FILE"] = ws.fileURL.path
        env["AERODECK_VAULT"] = ws.vault.trimmed
        env["AERODECK_HERDR"] = ws.herdr.trimmed
        env["AERODECK_HERDR_MACHINE"] = ws.herdrMachine.trimmed
        return env
    }
}
