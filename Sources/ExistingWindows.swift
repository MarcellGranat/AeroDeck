import AppKit

/// Before launching: deal with windows already sitting on the target AeroSpace workspace.
struct ExistingWindow {
    let id: String
    let app: String
    let bundle: String
    let title: String
}

struct ExistingChoice {
    let policy: Workspace.ExistingPolicy
    let moveTo: String   // "" = first empty workspace
    let remember: Bool
}

extension AppModel {
    static let ownBundleID = Bundle.main.bundleIdentifier ?? "dev.aerodeck.AeroDeck"

    func windows(on workspace: String) async -> [ExistingWindow] {
        let (code, out) = await Shell.aerospace([
            "list-windows", "--workspace", workspace,
            "--format", "%{window-id}|%{app-bundle-id}|%{app-name}|%{window-title}",
        ])
        guard code == 0 else { return [] }
        return out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3, !parts[0].trimmed.isEmpty else { return nil }
            let w = ExistingWindow(id: parts[0].trimmed, app: parts[2], bundle: parts[1],
                                   title: parts.count > 3 ? parts[3] : "")
            return w.bundle == Self.ownBundleID ? nil : w
        }
    }

    /// Workspaces in natural order, and the ones that currently hold windows
    /// (AeroDeck's own windows don't count).
    func workspaceOccupancy() async -> (names: [String], used: Set<String>) {
        let (_, wins) = await Shell.aerospace(["list-windows", "--all", "--format", "%{workspace}|%{app-bundle-id}"])
        var used = Set<String>()
        for line in wins.split(separator: "\n") {
            let p = line.split(separator: "|", maxSplits: 1).map { String($0).trimmed }
            guard let name = p.first, !name.isEmpty else { continue }
            if p.count > 1 && p[1] == Self.ownBundleID { continue }
            used.insert(name)
        }
        let (_, all) = await Shell.aerospace(["list-workspaces", "--all"])
        let names = all.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return (names, used)
    }

    /// First AeroSpace workspace with no windows, other than `excluding`.
    /// If every workspace is busy, the next number after the highest one.
    func firstEmptyWorkspace(excluding: String) async -> String {
        let (names, used) = await workspaceOccupancy()
        if let n = names.first(where: { $0 != excluding && !used.contains($0) }) { return n }
        let highest = names.compactMap { Int($0) }.max() ?? 0
        return String(highest + 1)
    }

    /// Turn a workspace's AeroSpace field into a concrete workspace:
    ///   ""       -> first empty workspace
    ///   "2,3,4"  -> first of those that's empty (else the first one)
    ///   "6"      -> 6
    func resolveTarget(_ raw: String) async -> String {
        let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if parts.count == 1 { return parts[0] }
        if parts.isEmpty { return await firstEmptyWorkspace(excluding: "") }
        let (_, used) = await workspaceOccupancy()
        return parts.first { !used.contains($0) } ?? parts[0]
    }

    /// Returns false if the user cancelled the launch.
    func prepareTargetWorkspace(_ ws: Workspace) async -> (proceed: Bool, note: String) {
        let target = ws.aerospaceWorkspace.trimmed
        guard !target.isEmpty else { return (true, "") }
        let existing = await windows(on: target)
        guard !existing.isEmpty else { return (true, "") }

        var policy = Workspace.ExistingPolicy(rawValue: ws.existing) ?? .ask
        var dest = ws.moveTo.trimmed
        if policy == .ask {
            let all = aerospaceWorkspaces.filter { $0 != target }
            guard let choice = askAboutExisting(ws, target: target, windows: existing, workspaces: all) else {
                return (false, "")
            }
            policy = choice.policy
            dest = choice.moveTo
            if choice.remember, var updated = workspace(ws.id) {
                updated.existing = policy.rawValue
                updated.moveTo = policy == .move ? dest : updated.moveTo
                store.save(updated)
            }
        }

        let count = existing.count == 1 ? "1 window" : "\(existing.count) windows"
        switch policy {
        case .close:
            Herdr.keepPanes()
            for w in existing { _ = await Shell.aerospace(["close", "--window-id", w.id]) }
            try? await Task.sleep(nanoseconds: 300_000_000)
            return (true, "[aerodeck] closed \(count) on workspace \(target)\n")
        case .move:
            var d = dest
            if d.isEmpty { d = await firstEmptyWorkspace(excluding: target) }
            for w in existing {
                _ = await Shell.aerospace(["move-node-to-workspace", "--window-id", w.id, d])
            }
            return (true, "[aerodeck] moved \(count) from workspace \(target) to \(d)\n")
        case .leave, .ask:
            return (true, "")
        }
    }

    private func askAboutExisting(_ ws: Workspace, target: String, windows: [ExistingWindow],
                                  workspaces: [String]) -> ExistingChoice? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: nil)
        let n = windows.count
        alert.messageText = "Workspace \(target) already has \(n == 1 ? "a window" : "\(n) windows")"
        var lines = windows.prefix(6).map { w -> String in
            let t = w.title.trimmed
            return "• " + w.app + (t.isEmpty ? "" : " — " + (t.count > 48 ? String(t.prefix(48)) + "…" : t))
        }
        if n > 6 { lines.append("…and \(n - 6) more") }
        alert.informativeText = "What should happen to them before “\(ws.name)” opens?\n\n" + lines.joined(separator: "\n")

        let closeButton = alert.addButton(withTitle: "Close Them")
        closeButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Move Them")
        alert.addButton(withTitle: "Leave Them")
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\u{1b}"

        // Accessory: destination picker + remember checkbox.
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItem(withTitle: "First empty workspace")
        popup.lastItem?.representedObject = ""
        if !workspaces.isEmpty { popup.menu?.addItem(.separator()) }
        for name in workspaces {
            popup.addItem(withTitle: "Workspace \(name)")
            popup.lastItem?.representedObject = name
        }
        if !ws.moveTo.isEmpty, let i = popup.itemArray.firstIndex(where: { ($0.representedObject as? String) == ws.moveTo }) {
            popup.selectItem(at: i)
        }
        let moveLabel = NSTextField(labelWithString: "Move to:")
        let moveRow = NSStackView(views: [moveLabel, popup])
        moveRow.spacing = 8
        let remember = NSButton(checkboxWithTitle: "Remember my choice for this workspace", target: nil, action: nil)
        let stack = NSStackView(views: [moveRow, remember])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 56)
        alert.accessoryView = stack

        let response = alert.runModal()
        let dest = (popup.selectedItem?.representedObject as? String) ?? ""
        let rememberIt = remember.state == .on
        switch response {
        case .alertFirstButtonReturn: return ExistingChoice(policy: .close, moveTo: dest, remember: rememberIt)
        case .alertSecondButtonReturn: return ExistingChoice(policy: .move, moveTo: dest, remember: rememberIt)
        case .alertThirdButtonReturn: return ExistingChoice(policy: .leave, moveTo: dest, remember: rememberIt)
        default: return nil
        }
    }
}
