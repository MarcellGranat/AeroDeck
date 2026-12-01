import Foundation

/// A workspace is a plain bash script. Its settings live in a comment header:
///
///     #!/usr/bin/env bash
///     # aerodeck:name = Thesis
///     # aerodeck:workspace = T
///     # aerodeck:dir = ~/projects/thesis
///     # aerodeck:hotkey = ctrl+opt+t
///     # aerodeck:ghostty = true
///     # aerodeck:vault = Thesis
///     # aerodeck:obsidian = true
///     # aerodeck:herdr = thesis
///     # aerodeck:herdr_machine = m1
///     # aerodeck:icon = book
///
///     ad_obsidian "Thesis"
///     ad_claude
///
/// Everything below the header is the script body that runs on launch.
struct Workspace: Identifiable, Hashable {
    var fileURL: URL
    var name: String
    var aerospaceWorkspace: String
    var directory: String
    var hotkey: String
    var openGhostty: Bool
    var icon: String
    var body: String
    /// What to do with windows already on the AeroSpace workspace: ask | close | move | leave
    var existing: String = "ask"
    /// Where "move" sends them; empty = first empty workspace.
    var moveTo: String = ""
    /// Reusable: can be open several times. Otherwise "fixed": only once.
    var isTemplate: Bool = false
    /// Kept, but left out of the launcher.
    var isArchived: Bool = false
    /// Obsidian vault of this workspace: new Obsidian windows show it. Empty = none.
    var vault: String = ""
    /// Open the vault on launch.
    var openVault: Bool = false
    /// Herdr workspace whose terminals open on launch, one window each. Empty = none.
    var herdr: String = ""
    /// Saved herdr machine it lives on. Empty = this Mac.
    var herdrMachine: String = ""

    var id: String { fileURL.path }
    var expandedDirectory: String { directory.expandingTilde }
    var hotkeyCombo: KeyCombo? { KeyCombo(string: hotkey) }
    /// Empty ("first empty workspace") or a preference list like "2,3,4".
    var isDynamicTarget: Bool {
        let t = aerospaceWorkspace.trimmed
        return t.isEmpty || t.contains(",")
    }

    static let headerPrefix = "# aerodeck:"

    static func parse(_ text: String, url: URL) -> Workspace {
        var meta: [String: String] = [:]
        var bodyLines: [String] = []
        var inHeader = true
        var isFirst = true

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if inHeader {
                if isFirst && line.hasPrefix("#!") { isFirst = false; continue }
                isFirst = false
                if line.hasPrefix(headerPrefix) {
                    let kv = line.dropFirst(headerPrefix.count)
                    if let eq = kv.firstIndex(of: "=") {
                        let k = kv[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
                        let v = kv[kv.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                        meta[k] = v
                    }
                    continue
                }
                inHeader = false
                if line.isEmpty { continue }   // the blank separator line we write
            }
            bodyLines.append(raw)
        }
        while let last = bodyLines.last, last.trimmed.isEmpty { bodyLines.removeLast() }

        let fallbackName = url.deletingPathExtension().lastPathComponent
        return Workspace(
            fileURL: url,
            name: meta["name"].flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName,
            aerospaceWorkspace: meta["workspace"] ?? "",
            directory: meta["dir"] ?? "",
            hotkey: meta["hotkey"] ?? "",
            openGhostty: ["true", "yes", "1", "on"].contains((meta["ghostty"] ?? "").lowercased()),
            icon: meta["icon"].flatMap { $0.isEmpty ? nil : $0 } ?? "square.grid.2x2",
            body: bodyLines.joined(separator: "\n"),
            existing: ExistingPolicy(rawValue: (meta["existing"] ?? "").lowercased())?.rawValue ?? "ask",
            moveTo: meta["move_to"] ?? "",
            isTemplate: ["true", "yes", "1", "on"].contains((meta["template"] ?? "").lowercased()),
            isArchived: ["true", "yes", "1", "on"].contains((meta["archived"] ?? "").lowercased()),
            vault: meta["vault"] ?? "",
            openVault: ["true", "yes", "1", "on"].contains((meta["obsidian"] ?? "").lowercased()),
            herdr: meta["herdr"] ?? "",
            herdrMachine: meta["herdr_machine"] ?? ""
        )
    }

    func serialized() -> String {
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: " ").trimmed }
        var out = "#!/usr/bin/env bash\n"
        out += "\(Self.headerPrefix)name = \(clean(name))\n"
        out += "\(Self.headerPrefix)workspace = \(clean(aerospaceWorkspace))\n"
        out += "\(Self.headerPrefix)dir = \(clean(directory))\n"
        out += "\(Self.headerPrefix)hotkey = \(clean(hotkey))\n"
        out += "\(Self.headerPrefix)ghostty = \(openGhostty ? "true" : "false")\n"
        if !vault.trimmed.isEmpty {
            out += "\(Self.headerPrefix)vault = \(clean(vault))\n"
            out += "\(Self.headerPrefix)obsidian = \(openVault ? "true" : "false")\n"
        }
        if !herdr.trimmed.isEmpty {
            out += "\(Self.headerPrefix)herdr = \(clean(herdr))\n"
            if !herdrMachine.trimmed.isEmpty { out += "\(Self.headerPrefix)herdr_machine = \(clean(herdrMachine))\n" }
        }
        out += "\(Self.headerPrefix)icon = \(clean(icon))\n"
        out += "\(Self.headerPrefix)existing = \(clean(existing))\n"
        if !moveTo.trimmed.isEmpty { out += "\(Self.headerPrefix)move_to = \(clean(moveTo))\n" }
        if isTemplate { out += "\(Self.headerPrefix)template = true\n" }
        if isArchived { out += "\(Self.headerPrefix)archived = true\n" }
        out += "\n"
        var b = body
        while b.hasSuffix("\n") { b.removeLast() }
        out += b + "\n"
        return out
    }

    static let helpComment = """
    # Runs every time you launch this workspace, right after AeroDeck has
    # switched AeroSpace to it. Helpers (from AeroDeck's lib.sh):
    #   ad_ghostty [dir] [command]   new Ghostty window on this workspace
    #   ad_claude [dir] [args]       Ghostty window running Claude Code
    #   ad_obsidian <vault> [file]   open an Obsidian vault here
    #   ad_herdr <name> [machine]    a window per terminal of a herdr workspace
    #   ad_open <app> [args]         open a NEW window of an app (name or bundle id) here
    #   ad_safari [url]              new Safari tab on this workspace (new window if none here)
    #   ad_link <url>                open a deep link (claude://…), bring its window here
    #   ad_move_all <app>            move every window of an app here
    #   aero <args>                  the aerospace CLI
    # Variables: $AERODECK_NAME $AERODECK_WORKSPACE $AERODECK_DIR $AERODECK_VAULT
    """

    static func template(name: String, url: URL) -> Workspace {
        Workspace(fileURL: url, name: name, aerospaceWorkspace: "", directory: "~",
                  hotkey: "", openGhostty: true, icon: "square.grid.2x2",
                  body: helpComment + "\n\n# ad_obsidian \"Notes\"\n# ad_claude\n")
    }

    static func example(url: URL) -> Workspace {
        Workspace(fileURL: url, name: "Example Project", aerospaceWorkspace: "9", directory: "~",
                  hotkey: "", openGhostty: true, icon: "sparkles",
                  body: helpComment + """


                  # ad_obsidian "Notes"
                  # ad_claude "$AERODECK_DIR" --continue
                  ad_log "Hello from $AERODECK_NAME on workspace $AERODECK_WORKSPACE"
                  """)
    }

    enum ExistingPolicy: String, CaseIterable, Identifiable {
        case ask, close, move, leave
        var id: String { rawValue }
        var label: String {
            switch self {
            case .ask: return "Ask me"
            case .close: return "Close them"
            case .move: return "Move them to another workspace"
            case .leave: return "Leave them"
            }
        }
    }

    static let iconChoices = [
        "square.grid.2x2", "sparkles", "terminal", "chevron.left.forwardslash.chevron.right",
        "book", "doc.text", "brain.head.profile", "graduationcap", "flask", "chart.bar",
        "paintbrush", "music.note", "briefcase", "house", "globe", "server.rack",
        "hammer", "cpu", "leaf", "bolt", "star", "flame", "cube", "gamecontroller",
    ]
}
