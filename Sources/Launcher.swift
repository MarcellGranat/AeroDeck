import AppKit
import SwiftUI

@MainActor
final class LauncherState: ObservableObject {
    @Published var query = ""
    @Published var index = 0
    @Published var showToken = 0
    @Published var workspaces: [Workspace] = []
}

/// One launcher row. A fixed workspace has one; a template has one that opens a new
/// instance, plus one for every instance that is already open.
struct LauncherItem: Identifiable {
    let ws: Workspace
    let instance: String?   // AeroSpace workspace it is open on; nil = not open / "new"

    var id: String { ws.id + "#" + (instance ?? "") }
}

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Spotlight-style floating panel, toggled by the global launcher hotkey.
@MainActor
final class LauncherController: NSObject, NSWindowDelegate {
    let state = LauncherState()
    private unowned let model: AppModel
    private var panel: LauncherPanel?
    private var monitor: Any?
    private var shownAt = Date.distantPast

    init(model: AppModel) { self.model = model }

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        let p = panel ?? makePanel()
        model.store.reload()                       // pick up scripts added since last time
        state.workspaces = model.store.workspaces
        if let host = p.contentView as? NSHostingView<AnyView> { host.rootView = makeRoot() }
        state.query = ""
        state.index = 0
        state.showToken += 1
        Task { @MainActor [weak self] in
            await self?.model.updateStatus()
            guard let self, self.state.index == 0, self.state.query.isEmpty else { return }
            self.selectCurrent()
        }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            let size = p.frame.size
            p.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.62 - size.height / 2))
        }
        shownAt = Date()
        p.makeKeyAndOrderFront(nil)
        installMonitor()
    }

    /// The row of the AeroSpace workspace you are on, else the first.
    func selectCurrent() {
        state.index = items().firstIndex { $0.instance != nil && $0.instance == model.focusedWorkspace } ?? 0
    }

    func hide() {
        guard let p = panel, p.isVisible else { return }
        p.orderOut(nil)
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }

    private func matches() -> [Workspace] {
        let q = state.query.trimmed
        let all = (state.workspaces.isEmpty ? model.store.workspaces : state.workspaces).filter { !$0.isArchived }
        guard !q.isEmpty else { return all }
        let matches = all.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.aerospaceWorkspace.localizedCaseInsensitiveContains(q)
                || $0.directory.localizedCaseInsensitiveContains(q)
                || model.openNumbers($0).contains { titleMatches($0, q) }
        }
        return matches
    }

    /// While searching: exact AeroSpace workspace match ("T") first, then name prefix matches.
    private func searchRank(_ w: Workspace) -> Int {
        let q = state.query.trimmed
        if q.isEmpty { return 0 }
        if w.aerospaceWorkspace.caseInsensitiveCompare(q) == .orderedSame { return 0 }
        if w.name.lowercased().hasPrefix(q.lowercased()) { return 1 }
        return 2
    }

    private func titleMatches(_ number: String, _ q: String) -> Bool {
        model.terminalTitle(on: number)?.localizedCaseInsensitiveContains(q) ?? false
    }

    /// Found only through a window title: list just those windows, so ↩ goes there.
    private func narrowed(_ items: [LauncherItem], for ws: Workspace) -> [LauncherItem] {
        let q = state.query.trimmed
        guard !q.isEmpty, ![ws.name, ws.aerospaceWorkspace, ws.directory]
            .contains(where: { $0.localizedCaseInsensitiveContains(q) }) else { return items }
        return items.filter { item in item.instance.map { titleMatches($0, q) } ?? false }
    }

    /// What is open comes first, in AeroSpace order; templates waiting to be opened come last.
    func items() -> [LauncherItem] {
        func group(_ item: LauncherItem) -> Int {
            if item.instance != nil { return 0 }
            return item.ws.isTemplate ? 2 : 1
        }
        let all = matches().flatMap { ws in narrowed(rows(for: ws), for: ws) }
        return all.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            let (rx, ry) = (searchRank(x.ws), searchRank(y.ws))
            if rx != ry { return rx < ry }
            if group(x) != group(y) { return group(x) < group(y) }
            if let m = x.instance, let n = y.instance, m != n {
                return m.localizedStandardCompare(n) == .orderedAscending   // "2" before "10"
            }
            return a.offset < b.offset
        }.map(\.element)
    }

    private func rows(for ws: Workspace) -> [LauncherItem] {
        let open = model.openNumbers(ws)
        if ws.isTemplate {
            return [LauncherItem(ws: ws, instance: nil)] + open.map { LauncherItem(ws: ws, instance: $0) }
        }
        return [LauncherItem(ws: ws, instance: open.last)]
    }

    func close(_ item: LauncherItem) {
        guard let n = item.instance else { return }
        hide()
        model.closeWorkspace(item.ws.id, on: n)
    }

    enum Action { case open, relaunch, newWindow(QuickApp), close }

    func perform(_ action: Action) {
        let list = items()
        guard list.indices.contains(state.index) else { return }
        let item = list[state.index]
        let id = item.ws.id
        // The "new" row of a template has no number of its own: "" = current workspace.
        let place = item.instance ?? (item.ws.isTemplate ? "" : nil)
        hide()
        switch action {
        case .open: model.activate(id, on: item.instance)
        case .relaunch: model.launch(id, replacing: item.instance)
        case .newWindow(let app): model.newWindow(app, in: id, on: place)
        case .close:
            if item.ws.isTemplate && item.instance == nil { NSSound.beep() }
            else { model.closeWorkspace(id, on: item.instance) }
        }
    }

    func edit() {
        let list = items()
        guard list.indices.contains(state.index) else { return }
        model.selection = list[state.index].ws.id
        hide()
        model.showMainWindow()
    }

    private func moveSelection(_ delta: Int) {
        let count = items().count
        guard count > 0 else { return }
        state.index = (state.index + delta + count) % count
    }

    private func installMonitor() {
        if monitor != nil { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            let cmd = event.modifierFlags.contains(.command)
            switch event.keyCode {
            case 53: self.hide(); return nil                         // esc
            case 125: self.moveSelection(1); return nil              // down
            case 126: self.moveSelection(-1); return nil             // up
            case 36, 76:                                             // return / enter
                if cmd { self.perform(.newWindow(.ghostty)) }
                else if event.modifierFlags.contains(.option) { self.perform(.relaunch) }
                else { self.perform(.open) }
                return nil
            case 1 where cmd: self.perform(.newWindow(.safari)); return nil    // ⌘S
            case 31 where cmd: self.perform(.newWindow(.obsidian)); return nil // ⌘O
            case 13 where cmd: self.perform(.close); return nil                // ⌘W
            case 14 where cmd: self.edit(); return nil               // ⌘E
            default:
                if event.modifierFlags.contains(.control) {
                    if event.keyCode == 45 { self.moveSelection(1); return nil }   // ⌃N
                    if event.keyCode == 35 { self.moveSelection(-1); return nil }  // ⌃P
                }
                return event
            }
        }
    }

    private func makePanel() -> LauncherPanel {
        let p = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.delegate = self
        let host = NSHostingView(rootView: makeRoot())
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 380)
        p.contentView = host
        panel = p
        return p
    }

    private func makeRoot() -> AnyView {
        AnyView(LauncherView(controller: self)
            .environmentObject(state)
            .environmentObject(model)
            .environmentObject(model.store)
            .environmentObject(model.runner))
    }

    nonisolated func windowDidResignKey(_ notification: Notification) {
        Task { @MainActor in
            // Ignore the focus blip right after opening (e.g. from the hotkey's app).
            if Date().timeIntervalSince(self.shownAt) < 0.4 {
                self.panel?.makeKeyAndOrderFront(nil)
                return
            }
            self.hide()
        }
    }
}

struct LauncherView: View {
    let controller: LauncherController
    @EnvironmentObject private var state: LauncherState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: WorkspaceStore
    @EnvironmentObject private var runner: Runner
    @FocusState private var focused: Bool

    init(controller: LauncherController) { self.controller = controller }

    var body: some View {
        let items = controller.items()
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.3.group")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Open a workspace…", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20, weight: .regular))
                    .focused($focused)
                if let f = model.focusedWorkspace {
                    Text("on \(f)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(.quaternary))
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 56)

            Divider().opacity(0.6)

            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.tertiary)
                    Text(store.workspaces.allSatisfy(\.isArchived) ? "No workspaces yet" : "No matches")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                let shown = item.instance
                                    ?? (item.ws.isTemplate || item.ws.isDynamicTarget ? "" : item.ws.aerospaceWorkspace.trimmed)
                                LauncherRow(ws: item.ws,
                                            selected: i == state.index,
                                            running: (item.instance == nil || !item.ws.isTemplate) && runner.isRunning(item.ws.id),
                                            shown: shown,
                                            isFocused: !shown.isEmpty && shown == model.focusedWorkspace,
                                            windows: item.instance.flatMap { model.windowCounts[$0] } ?? 0,
                                            instance: item.instance,
                                            title: item.instance.flatMap { model.terminalTitle(on: $0) },
                                            close: { controller.close(item) })
                                    .id(item.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) { state.index = i; controller.perform(.open) }
                                    .onTapGesture { state.index = i }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: state.index) { i in
                        if items.indices.contains(i) {
                            withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(items[i].id) }
                        }
                    }
                }
            }

            Divider().opacity(0.6)
            HStack(spacing: 14) {
                hint("↩", "Open")
                hint("⌥↩", "Relaunch")
                hint("⌘↩", "New Ghostty")
                hint("⌘W", "Close")
                hint("⌘E", "Edit")
                Spacer()
                hint("esc", "Hide")
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
        }
        .frame(width: 560, height: 380)
        .background(VisualEffect(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .onAppear { focused = true }
        .onChange(of: state.showToken) { _ in
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: state.query) { q in
            if q.isEmpty { controller.selectCurrent() } else { state.index = 0 }
        }
        .onReceive(store.$workspaces) { list in
            if list != state.workspaces { state.workspaces = list }
        }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            Text(label).font(.system(size: 11)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(.secondary)
    }
}

struct LauncherRow: View {
    let ws: Workspace
    let selected: Bool
    let running: Bool
    let shown: String
    let isFocused: Bool
    let windows: Int
    let instance: String?
    let title: String?
    let close: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            WorkspaceIcon(symbol: ws.icon, size: 30, highlighted: selected)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(heading).font(.system(size: 14, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    // What is open must not look like a template waiting to be opened.
                    if instance != nil {
                        tag("Open", "circle.fill", tint: .green)
                    } else if ws.isTemplate {
                        tag("Template", "plus.square.on.square", tint: .primary)
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if running { ProgressView().controlSize(.small) }
            if windows > 0 {
                Label("\(windows)", systemImage: "macwindow")
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
            if let hk = KeyCombo.display(ws.hotkey) {
                Text(hk)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
            WorkspaceBadge(name: shown, focused: isFocused, inverted: selected, dynamic: ws.isDynamicTarget)
            // Kept in the layout when hidden, so the badges line up.
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 15))
            }
            .buttonStyle(.plain)
            .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
            .help("Close its windows (pick from the list)")
            .opacity(instance == nil ? 0 : 1)
            .disabled(instance == nil)
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor : Color.clear)
        )
    }

    private var isOpenCopy: Bool { ws.isTemplate && instance != nil }

    /// An open copy of a template goes by its window title, when there is one.
    private var heading: String { isOpenCopy ? (title ?? ws.name) : ws.name }

    private func tag(_ text: String, _ symbol: String, tint: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(selected ? Color.white : tint)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill((selected ? Color.white : tint).opacity(0.15)))
            .fixedSize()
    }

    private var subtitle: String {
        if ws.isTemplate {
            guard let instance else { return "Opens a new one" }
            // The name moves down here when the title has taken its place.
            return title == nil ? "Open on workspace \(instance)" : "\(ws.name) · workspace \(instance)"
        }
        if let instance, let title { return "Workspace \(instance) · \(title)" }
        return ws.directory.isEmpty ? "~" : ws.directory
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}
