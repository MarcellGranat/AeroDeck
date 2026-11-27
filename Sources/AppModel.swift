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
    @Published private(set) var aerospaceWorkspaces: [String] = []
    @Published private(set) var aerospaceStatus: String?   // nil = OK, else error text
    @Published private(set) var hotkeyConflicts: [String] = []
    /// Where dynamic workspaces ("first empty", "2,3,4") last opened.
    @Published var lastResolved: [String: String] = [:] {
        didSet { UserDefaults.standard.set(lastResolved, forKey: "lastResolved") }
    }

    var openMainWindowAction: (() -> Void)?
    private lazy var launcher = LauncherController(model: self)
    private lazy var closer = CloserController(model: self)
    private var cancellables = Set<AnyCancellable>()
    private var prefsSignature = ""
    private var started = false
    private var pendingLaunches = 0

    private init() {
        Prefs.registerDefaults()
        store = WorkspaceStore(folder: Prefs.workspacesFolderURL)
        runner = Runner()
        selection = UserDefaults.standard.string(forKey: Prefs.Key.lastSelection)
        lastResolved = (UserDefaults.standard.dictionary(forKey: "lastResolved") as? [String: String]) ?? [:]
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
    }

    // MARK: Preferences

    func applyPrefs(force: Bool) {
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

    /// The AeroSpace workspace to show for a workspace: its fixed one, or where it last opened.
    func displayWorkspace(_ ws: Workspace) -> String {
        ws.isDynamicTarget ? (lastResolved[ws.id] ?? "") : ws.aerospaceWorkspace.trimmed
    }

    var selectedWorkspace: Workspace? {
        store.workspaces.first { $0.id == selection }
    }

    func workspace(_ id: String) -> Workspace? { store.workspaces.first { $0.id == id } }

    func launch(_ id: String) {
        guard let ws = workspace(id) else { return }
        launcher.hide()
        pendingLaunches += 1
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.pendingLaunches -= 1 }
            let target = await self.resolveTarget(ws.aerospaceWorkspace)
            var resolved = ws
            resolved.aerospaceWorkspace = target
            let (proceed, note) = await self.prepareTargetWorkspace(resolved)
            guard proceed else { return }
            self.claim(target, for: id)
            var current = self.workspace(id) ?? ws
            current.aerospaceWorkspace = target
            let picked = ws.isDynamicTarget ? "[aerodeck] picked workspace \(target)\n" : ""
            self.runner.launch(current, preface: picked + note)
            self.refreshSoon()
        }
    }

    /// Record that `id` now lives on `target`. Whatever opened there before loses it,
    /// so activating that one launches it again instead of jumping to these windows.
    private func claim(_ target: String, for id: String) {
        var map = lastResolved.filter { $0.value != target }
        map[id] = target
        lastResolved = map
    }

    /// A launch is being prepared, or a script is still running.
    var isLaunching: Bool { pendingLaunches > 0 || runner.isBusy }

    /// Forget whatever was recorded on an AeroSpace workspace.
    func release(_ target: String) {
        lastResolved = lastResolved.filter { $0.value != target }
    }

    /// Its windows were moved: whatever lived on `from` now lives on `to`.
    func relocate(from: String, to: String) {
        lastResolved = lastResolved.mapValues { $0 == from ? to : $0 }
    }

    /// Where a workspace lives right now: its fixed AeroSpace workspace, or where it last opened.
    func target(for ws: Workspace) -> String {
        ws.isDynamicTarget ? (lastResolved[ws.id] ?? "") : ws.aerospaceWorkspace.trimmed
    }

    /// Enter / shortcut / menu: if the workspace is already open (its AeroSpace
    /// workspace has windows since it was launched), just go there; else launch it.
    func activate(_ id: String) {
        guard workspace(id) != nil else { return }
        launcher.hide()
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let t = self.lastResolved[id], !t.isEmpty {
                let open = await self.windows(on: t)
                if !open.isEmpty {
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

    /// New Ghostty / Safari / Obsidian window on a workspace (its AeroSpace workspace,
    /// or the current one if it hasn't opened yet). Existing windows elsewhere stay put.
    func newWindow(_ app: QuickApp, in id: String) {
        guard var ws = workspace(id) else { return }
        launcher.hide()
        ws.aerospaceWorkspace = target(for: ws)   // "" = current workspace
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
            if !focused.isEmpty, var ws = self.store.workspaces.first(where: { self.target(for: $0) == focused }) {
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
    func closeWorkspace(_ id: String) {
        guard let ws = workspace(id) else { return }
        launcher.hide()
        let t = target(for: ws)
        guard !t.isEmpty else { NSSound.beep(); return }   // never launched: nothing to close
        closer.show(workspace: t, preselectAll: true, heading: "Close “\(ws.name)”", workspaceID: id)
    }

    func closeSelectedWorkspace() { if let id = selection { closeWorkspace(id) } }

    /// After a workspace was closed: next Enter launches it instead of going there.
    func forgetLaunch(_ id: String) {
        lastResolved[id] = nil
    }

    func ghostty(_ id: String) { newWindow(.ghostty, in: id) }
    func ghosttyInFocused() { newWindowOnFocused(.ghostty) }

    func launchSelected() { if let id = selection { launch(id) } }
    func ghosttySelected() { if let id = selection { ghostty(id) } }
    func newWindowSelected(_ app: QuickApp) { if let id = selection { newWindow(app, in: id) } }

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
        Task { @MainActor [weak self] in
            let (code, focused) = await Shell.aerospace(["list-workspaces", "--focused"])
            guard let self else { return }
            if code != 0 {
                self.aerospaceStatus = focused.trimmed.isEmpty
                    ? "Couldn't run aerospace at \(Env.aerospacePath)"
                    : focused.trimmed
                self.focusedWorkspace = nil
                self.windowCounts = [:]
                return
            }
            self.aerospaceStatus = nil
            self.focusedWorkspace = focused.trimmed
            let (_, wins) = await Shell.aerospace(["list-windows", "--all", "--format", "%{workspace}"])
            var counts: [String: Int] = [:]
            for line in wins.split(separator: "\n") { counts[line.trimmingCharacters(in: .whitespaces), default: 0] += 1 }
            self.windowCounts = counts
            let (_, all) = await Shell.aerospace(["list-workspaces", "--all"])
            self.aerospaceWorkspaces = all.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        }
    }
}
