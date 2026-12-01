import AppKit
import Combine
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let store: WorkspaceStore
    let runner: Runner

    @Published var selection: String? {
        didSet { UserDefaults.standard.set(selection, forKey: Prefs.Key.lastSelection) }
    }
    @Published private(set) var focusedWorkspace: String?
    @Published private(set) var windowCounts: [String: Int] = [:]
    /// Ghostty window titles per AeroSpace workspace. Empty with any other terminal.
    @Published private(set) var terminalTitles: [String: [String]] = [:]
    @Published private(set) var aerospaceWorkspaces: [String] = []
    @Published private(set) var aerospaceStatus: String?   // nil = OK, else error text
    @Published private(set) var hotkeyConflicts: [String] = []
    /// AeroSpace workspaces as shown in the menu bar. Empty = just the icon.
    @Published var marks: [WorkspaceMark] = []
    /// Herdr agent state by workspace id.
    var agentStates: [String: AgentState] = [:]
    /// Herdr machines with a status request still running.
    var askingMachines: Set<String> = []
    /// When a remote machine may be asked again, and which answered last time.
    var machineDue: [String: Date] = [:]
    var machineAnswers: Set<String> = []
    /// Where each workspace is currently open.
    @Published var opened = OpenRegistry() {
        didSet { UserDefaults.standard.set(opened.map, forKey: "openedOn") }
    }

    var openMainWindowAction: (() -> Void)?
    private lazy var launcher = LauncherController(model: self)
    private lazy var closer = CloserController(model: self)
    private let focusBorder = FocusBorder()
    private var cancellables = Set<AnyCancellable>()
    private var prefsSignature = ""
    private var started = false
    private var pendingLaunches = 0

    private init() {
        Prefs.registerDefaults()
        store = WorkspaceStore(folder: Prefs.workspacesFolderURL)
        runner = Runner()
        selection = UserDefaults.standard.string(forKey: Prefs.Key.lastSelection)
        if let saved = UserDefaults.standard.dictionary(forKey: "openedOn") as? [String: [String]] {
            opened = OpenRegistry(map: saved)
        } else {   // older versions remembered one number per workspace
            let old = (UserDefaults.standard.dictionary(forKey: "lastResolved") as? [String: String]) ?? [:]
            opened = OpenRegistry(map: old.mapValues { [$0] })
        }
    }

    func start() {
        guard !started else { return }
        started = true
        Library.install()
        store.ensureFolder()
        store.seedIfNeeded()
        store.reload()
        store.watch()
        if selection == nil || !store.workspaces.contains(where: { $0.id == selection }) {
            selection = store.workspaces.first?.id
        }

        HotKeyCenter.shared.install()
        applyPrefs(force: true)

        store.$workspaces
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.registerHotkeys() }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.applyPrefs(force: false) }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshStatus() }
            }
            .store(in: &cancellables)

        refreshStatus()
        watchForEmptyWorkspaces()
        watchAgents()

        // Shutting down closes every window: that must not end herdr panes.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willPowerOffNotification)
            .sink { _ in Herdr.keepPanes(extra: 600) }
            .store(in: &cancellables)
    }

    // MARK: Preferences

    func applyPrefs(force: Bool) {
        focusBorder.apply()   // cheap, and restyling shouldn't re-register shortcuts
        let sig = [Prefs.appearance, Prefs.workspacesFolder, String(Prefs.showDockIcon),
                   Prefs.launcherHotkey, Prefs.ghosttyHotkey, Prefs.safariHotkey, Prefs.obsidianHotkey,
                   Prefs.closeHotkey,
                   Prefs.aerospacePath,
                   Prefs.extraPath].joined(separator: "|")
        guard force || sig != prefsSignature else { return }
        prefsSignature = sig

        switch Prefs.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }

        let policy: NSApplication.ActivationPolicy = Prefs.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if policy == .regular { NSApp.activate(ignoringOtherApps: true) }
        }

        if store.folder.standardizedFileURL != Prefs.workspacesFolderURL.standardizedFileURL {
            store.setFolder(Prefs.workspacesFolderURL)
            selection = store.workspaces.first?.id
        }

        registerHotkeys()
        if !force { refreshStatus() }
    }

    func registerHotkeys() {
        let hk = HotKeyCenter.shared
        hk.unregisterAll()
        var conflicts: [String] = []

        if let c = KeyCombo(string: Prefs.launcherHotkey) {
            if !hk.register(c, { [weak self] in self?.toggleLauncher() }) {
                conflicts.append("\(c.display) (Launcher)")
            }
        }
        if let c = KeyCombo(string: Prefs.closeHotkey) {
            if !hk.register(c, { [weak self] in self?.showCloser() }) {
                conflicts.append("\(c.display) (Close windows)")
            }
        }
        for (app, combo) in [(QuickApp.ghostty, Prefs.ghosttyHotkey), (.safari, Prefs.safariHotkey),
                             (.obsidian, Prefs.obsidianHotkey)] {
            guard let c = KeyCombo(string: combo) else { continue }
            if !hk.register(c, { [weak self] in self?.newWindowOnFocused(app) }) {
                conflicts.append("\(c.display) (\(app.rawValue) here)")
            }
        }
        for ws in store.workspaces {
            guard let c = ws.hotkeyCombo else { continue }
            let id = ws.id
            if !hk.register(c, { [weak self] in self?.activate(id) }) {
                conflicts.append("\(c.display) (\(ws.name))")
            }
        }
        if conflicts != hotkeyConflicts { hotkeyConflicts = conflicts }
    }

    // MARK: Actions

    /// The AeroSpace workspace to show for a workspace: where it last opened, or its fixed one.
    func displayWorkspace(_ ws: Workspace) -> String { target(for: ws) }

    static let ghosttyBundleID = "com.mitchellh.ghostty"

    /// What the Ghostty windows on an AeroSpace workspace call themselves (herdr puts its
    /// workspace there). nil if there is nothing to show.
    func terminalTitle(on number: String) -> String? {
        terminalTitles[number].map { $0.joined(separator: " · ") }
    }

    /// The AeroSpace workspaces it is open on right now (as of the last status refresh).
    func openNumbers(_ ws: Workspace) -> [String] {
        let all = opened.numbers(of: ws.id).filter { (windowCounts[$0] ?? 0) > 0 }
        return ws.isTemplate ? all : Array(all.suffix(1))
    }

    var selectedWorkspace: Workspace? {
        store.workspaces.first { $0.id == selection }
    }

    func workspace(_ id: String) -> Workspace? { store.workspaces.first { $0.id == id } }

    /// Open it. A fixed workspace that is already open has its windows closed and is
    /// reopened on the same number; a template opens another one, unless `replacing`
    /// names the instance to reopen.
    func launch(_ id: String, replacing: String? = nil) {
        guard let ws = workspace(id) else { return }
        launcher.hide()
        pendingLaunches += 1
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.pendingLaunches -= 1 }
            let old = replacing ?? (ws.isTemplate ? nil : self.opened.numbers(of: id).last)
            var stale: [ExistingWindow] = []
            if let old { stale = await self.windows(on: old) }

            let target: String
            let note: String
            if let old, !stale.isEmpty {
                guard await self.closeAll(stale, on: old) else { return }
                target = old
                note = "[aerodeck] reopening on workspace \(old)\n"
            } else {
                var picked = await self.resolveTarget(ws.aerospaceWorkspace)
                // Never open a template on top of another instance of itself.
                if ws.isTemplate, self.opened.numbers(of: id).contains(picked),
                   !(await self.windows(on: picked)).isEmpty {
                    picked = await self.firstEmptyWorkspace(excluding: picked)
                }
                var resolved = ws
                resolved.aerospaceWorkspace = picked
                let (proceed, prepared) = await self.prepareTargetWorkspace(resolved)
                guard proceed else { return }
                target = picked
                note = (picked == ws.aerospaceWorkspace.trimmed ? "" : "[aerodeck] picked workspace \(picked)\n") + prepared
            }
            self.opened.claim(target, for: id, single: !ws.isTemplate)
            var current = self.workspace(id) ?? ws
            current.aerospaceWorkspace = target
            self.runner.launch(current, preface: note)
            self.refreshSoon()
        }
    }

    /// False if something is still there after a few seconds (a "really close?" dialog);
    /// that workspace is then shown instead of opening a second copy next to it.
    private func closeAll(_ windows: [ExistingWindow], on target: String) async -> Bool {
        Herdr.keepPanes()
        for w in windows { _ = await Shell.aerospace(["close", "--window-id", w.id]) }
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if await self.windows(on: target).isEmpty { return true }
        }
        _ = await Shell.aerospace(["workspace", target])
        return false
    }

    /// A launch is being prepared, or a script is still running.
    var isLaunching: Bool { pendingLaunches > 0 || runner.isBusy }

    /// Forget whatever was recorded on an AeroSpace workspace.
    func release(_ target: String) { opened.release(target) }

    /// Its windows were moved: whatever lived on `from` now lives on `to`.
    func relocate(from: String, to: String) { opened.relocate(from: from, to: to) }

    /// Where a workspace lives: where it last opened, else its fixed number, else "".
    func target(for ws: Workspace) -> String {
        opened.numbers(of: ws.id).last ?? (ws.isDynamicTarget ? "" : ws.aerospaceWorkspace.trimmed)
    }

    /// Enter / shortcut / menu. A fixed workspace that is open is just shown; a
    /// template opens another one. `on` shows that particular instance.
    func activate(_ id: String, on instance: String? = nil) {
        guard let ws = workspace(id) else { return }
        launcher.hide()
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let t = instance ?? (ws.isTemplate ? nil : self.opened.numbers(of: id).last) {
                if !(await self.windows(on: t)).isEmpty {
                    // Skip if already there, so auto-back-and-forth doesn't bounce away.
                    let (_, focused) = await Shell.aerospace(["list-workspaces", "--focused"])
                    if focused.trimmed != t { _ = await Shell.aerospace(["workspace", t]) }
                    self.refreshSoon()
                    return
                }
            }
            self.launch(id)
        }
    }

    /// New Ghostty / Safari / Obsidian window on a workspace (`on`, else where it lives,
    /// else the current one). Existing windows elsewhere stay put.
    func newWindow(_ app: QuickApp, in id: String, on instance: String? = nil) {
        guard var ws = workspace(id) else { return }
        launcher.hide()
        ws.aerospaceWorkspace = instance ?? target(for: ws)   // "" = current workspace
        runner.newWindow(app, env: Env.forWorkspace(ws),
                         cwd: ws.directory.isEmpty ? Env.home : ws.expandedDirectory, key: ws.id)
        refreshSoon()
    }

    /// New window on whatever AeroSpace workspace is focused right now.
    func newWindowOnFocused(_ app: QuickApp) {
        launcher.hide()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let (code, out) = await Shell.aerospace(["list-workspaces", "--focused"])
            let focused = code == 0 ? out.trimmed : ""
            var env: [String: String]
            if !focused.isEmpty, var ws = self.store.workspaces.first(where: {
                self.opened.numbers(of: $0.id).contains(focused) || self.target(for: $0) == focused
            }) {
                ws.aerospaceWorkspace = focused
                env = Env.forWorkspace(ws)
            } else {
                env = Env.base()
                env["AERODECK_WORKSPACE"] = focused
                env["AERODECK_DIR"] = Env.home
            }
            self.runner.newWindow(app, env: env, cwd: env["AERODECK_DIR"] ?? Env.home, key: Runner.focusedKey)
            self.refreshSoon()
        }
    }

    /// Pick windows on the focused AeroSpace workspace to close (or quit their apps).
    func showCloser() {
        launcher.hide()
        closer.show(workspace: nil, preselectAll: false, heading: "Close Windows")
    }

    /// Close a workspace: the picker for its AeroSpace workspace with every window
    /// (Safari windows and their tabs, terminals, …) already selected. ↩ confirms.
    func closeWorkspace(_ id: String, on instance: String? = nil) {
        guard let ws = workspace(id) else { return }
        launcher.hide()
        let t = instance ?? target(for: ws)
        guard !t.isEmpty else { NSSound.beep(); return }   // never launched: nothing to close
        closer.show(workspace: t, preselectAll: true, heading: "Close “\(ws.name)”", workspaceID: id,
                    herdr: ws.herdr.trimmed)
    }

    func closeSelectedWorkspace() { if let id = selection { closeWorkspace(id) } }

    /// Asked for in the close picker: end the workspace's herdr workspace too.
    func closeHerdr(_ id: String) {
        guard let ws = workspace(id) else { return }
        Task {
            let (code, out) = await Shell.capture(
                "/bin/bash", ["-c", "source \"$AERODECK_LIB\" || exit 1; ad_herdr_close"], env: Env.forWorkspace(ws))
            if code != 0 { NSLog("AeroDeck couldn't close the herdr workspace: %@", out) }
        }
    }

    /// After a workspace was closed: it no longer counts as open there.
    func forgetLaunch(_ id: String, on target: String) {
        opened.remove(target, from: id)
    }

    func ghostty(_ id: String) { newWindow(.ghostty, in: id) }
    func ghosttyInFocused() { newWindowOnFocused(.ghostty) }

    func launchSelected() { if let id = selection { launch(id) } }
    func ghosttySelected() { if let id = selection { ghostty(id) } }
    func newWindowSelected(_ app: QuickApp) { if let id = selection { newWindow(app, in: id) } }

    func setArchived(_ id: String, _ archived: Bool) {
        guard var ws = workspace(id) else { return }
        ws.isArchived = archived
        store.save(ws)
    }

    func newWorkspace() {
        if let ws = store.create(name: "New Workspace") {
            selection = ws.id
            showMainWindow()
        }
    }

    func toggleLauncher() { launcher.toggle() }

    func showMainWindow() {
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) {
            w.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowAction?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: AeroSpace status

    func refreshSoon() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self?.refreshStatus()
        }
    }

    func refreshStatus() {
        Task { @MainActor [weak self] in await self?.updateStatus() }
    }

    func updateStatus() async {
        let (code, focused) = await Shell.aerospace(["list-workspaces", "--focused"])
        if code != 0 {
            self.aerospaceStatus = focused.trimmed.isEmpty
                ? "Couldn't run aerospace at \(Env.aerospacePath)"
                : focused.trimmed
            self.focusedWorkspace = nil
            self.windowCounts = [:]
            self.terminalTitles = [:]
            return
        }
        self.aerospaceStatus = nil
        self.focusedWorkspace = focused.trimmed
        let (listed, wins) = await Shell.aerospace(["list-windows", "--all", "--format", "%{workspace}|%{app-bundle-id}|%{window-title}"])
        var counts: [String: Int] = [:]
        var titles: [String: [String]] = [:]
        for line in wins.split(separator: "\n") {
            let p = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            let number = p[0].trimmed
            counts[number, default: 0] += 1
            if p.count == 3, p[1] == Self.ghosttyBundleID, !p[2].trimmed.isEmpty {
                titles[number, default: []].append(p[2].trimmed)
            }
        }
        self.windowCounts = counts
        self.terminalTitles = titles
        // Closed by hand: stop counting it as open.
        if listed == 0, !self.isLaunching { self.opened.keep { counts[$0] != nil } }
        let (_, all) = await Shell.aerospace(["list-workspaces", "--all"])
        self.aerospaceWorkspaces = all.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
