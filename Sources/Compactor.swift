import Foundation

/// Optional: when a numbered AeroSpace workspace becomes empty, move the later ones
/// closer so no hole is left behind. AeroSpace has no "window closed" callback we can
/// hook without editing its config, so this polls.
enum Compaction {
    static let interval: UInt64 = 2_000_000_000

    struct Move: Equatable {
        let from: Int
        let to: Int
    }

    /// Numbers that AeroSpace's config ties to a monitor
    /// ([workspace-to-monitor-force-assignment]): a side screen is not a gap to close.
    static func monitorAssigned(config: String) -> Set<Int> {
        var inSection = false
        var numbers = Set<Int>()
        for raw in config.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inSection = line.hasPrefix("[workspace-to-monitor-force-assignment]")
            } else if inSection, !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") {
                let key = line[..<eq].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
                if let n = Int(key) { numbers.insert(n) }
            }
        }
        return numbers
    }

    /// For every emptied workspace, each later occupied one takes the place of the one
    /// before it. Pinned numbers never move and are never filled. Run the moves in order.
    static func plan(emptied: Set<Int>, occupied: Set<Int>, pinned: Set<Int>) -> [Move] {
        var used = occupied
        var moves: [Move] = []
        for gap in emptied.subtracting(pinned).subtracting(occupied).sorted(by: >) {
            var slot = gap
            for n in used.filter({ $0 > gap && !pinned.contains($0) }).sorted() {
                moves.append(Move(from: n, to: slot))
                used.remove(n)
                used.insert(slot)
                slot = n
            }
        }
        return moves
    }
}

extension AppModel {
    func watchForEmptyWorkspaces() {
        Task { @MainActor [weak self] in
            var previous: Set<Int>?
            var candidates = Set<Int>()   // emptied on the last poll, not yet confirmed
            while true {
                try? await Task.sleep(nanoseconds: Compaction.interval)
                guard let self else { return }
                // A launch empties and fills workspaces itself: start over afterwards.
                guard Prefs.compactWorkspaces, !self.isLaunching,
                      let occupied = await self.occupiedNumbers(), !self.isLaunching else {
                    previous = nil
                    candidates = []
                    continue
                }
                // Empty on two polls in a row, so a window being replaced doesn't count.
                let confirmed = candidates.subtracting(occupied)
                candidates = previous?.subtracting(occupied) ?? []
                previous = occupied
                guard !confirmed.isEmpty else { continue }
                await self.compact(emptied: confirmed, occupied: occupied)
                previous = nil
                candidates = []
            }
        }
    }

    /// Numbered workspaces holding windows (not counting AeroDeck's own), nil if
    /// aerospace couldn't be asked.
    private func occupiedNumbers() async -> Set<Int>? {
        let (code, out) = await Shell.aerospace(["list-windows", "--all", "--format", "%{workspace}|%{app-bundle-id}"])
        guard code == 0 else { return nil }
        var used = Set<Int>()
        for line in out.split(separator: "\n") {
            let p = line.split(separator: "|", maxSplits: 1).map { String($0).trimmed }
            if p.count > 1 && p[1] == Self.ownBundleID { continue }
            if let n = p.first.flatMap({ Int($0) }) { used.insert(n) }
        }
        return used
    }

    private func compact(emptied: Set<Int>, occupied: Set<Int>) async {
        // Workspaces with a fixed number stay where their script says they are, and
        // those assigned to a monitor stay on it.
        let (found, path) = await Shell.aerospace(["config", "--config-path"])
        let config = found == 0 ? (try? String(contentsOfFile: path.trimmed, encoding: .utf8)) ?? "" : ""
        let pinned = Set(store.workspaces.filter { !$0.isDynamicTarget }
            .compactMap { Int($0.aerospaceWorkspace.trimmed) })
            .union(Compaction.monitorAssigned(config: config))
        let moves = Compaction.plan(emptied: emptied, occupied: occupied, pinned: pinned)
        // Nothing lives on an emptied number any more.
        for n in emptied { release(String(n)) }
        guard !moves.isEmpty else { return }

        let (code, out) = await Shell.aerospace(["list-workspaces", "--focused"])
        var focused = code == 0 ? Int(out.trimmed) : nil
        let startedOn = focused
        for move in moves {
            guard !isLaunching else { break }
            for w in await windows(on: String(move.from)) {
                _ = await Shell.aerospace(["move-node-to-workspace", "--window-id", w.id, String(move.to)])
            }
            relocate(from: String(move.from), to: String(move.to))
            if focused == move.from { focused = move.to }
        }
        // Follow the windows you were looking at.
        if let focused, focused != startedOn { _ = await Shell.aerospace(["workspace", String(focused)]) }
        refreshSoon()
    }
}
