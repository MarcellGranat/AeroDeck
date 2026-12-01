import AppKit
import SwiftUI

/// A window as AeroSpace reports it.
struct WindowItem: Identifiable, Hashable {
    let id: String
    let bundle: String
    let app: String
    let title: String
    let workspace: String
}

@MainActor
final class CloserState: ObservableObject {
    @Published var workspace = ""          // AeroSpace workspace in scope
    @Published var allWorkspaces = false
    @Published var items: [WindowItem] = []
    @Published var selected: Set<String> = []
    @Published var index = 0
    @Published var heading = "Close Windows"
    var closingWorkspaceID: String?        // set by "Close Workspace"
    @Published var herdr = ""              // its herdr workspace, if it has one
    @Published var closeHerdr = false      // never preselected
}

/// Floating picker: choose windows (or their apps) and close them.
@MainActor
final class CloserController: NSObject, NSWindowDelegate {
    let state = CloserState()
    private unowned let model: AppModel
    private var panel: LauncherPanel?
    private var monitor: Any?
    private var shownAt = Date.distantPast

    static let neverQuit: Set<String> = ["com.apple.finder", AppModel.ownBundleID]

    init(model: AppModel) { self.model = model }

    /// workspace nil = the focused AeroSpace workspace.
    func show(workspace: String?, preselectAll: Bool, heading: String, workspaceID: String? = nil,
              herdr: String = "") {
        let p = panel ?? makePanel()
        state.heading = heading
        state.closingWorkspaceID = workspaceID
        state.herdr = herdr
        state.closeHerdr = false
        state.allWorkspaces = false
        state.items = []
        state.selected = []
        state.index = 0

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            let size = p.frame.size
            p.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.6 - size.height / 2))
        }
        shownAt = Date()
        p.makeKeyAndOrderFront(nil)
        installMonitor()

        Task { @MainActor in
            var ws = workspace ?? ""
            if ws.isEmpty {
                let (_, f) = await Shell.aerospace(["list-workspaces", "--focused"])
                ws = f.trimmed
            }
            self.state.workspace = ws
            await self.reload()
            if preselectAll { self.state.selected = Set(self.state.items.map(\.id)) }
        }
    }

    func hide() {
        guard let p = panel, p.isVisible else { return }
        p.orderOut(nil)
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }

    func reload() async {
        let scope = state.allWorkspaces ? ["--all"] : ["--workspace", state.workspace]
        let (code, out) = await Shell.aerospace(["list-windows"] + scope + [
            "--format", "%{window-id}|%{app-bundle-id}|%{workspace}|%{app-name}|%{window-title}",
        ])
        guard code == 0 else { state.items = []; return }
        let items = out.split(separator: "\n").compactMap { line -> WindowItem? in
            let p = line.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 4, !p[0].trimmed.isEmpty, p[1] != AppModel.ownBundleID else { return nil }
            return WindowItem(id: p[0].trimmed, bundle: p[1], app: p[3],
                              title: p.count > 4 ? p[4] : "", workspace: p[2].trimmed)
        }
        .sorted {
            if $0.workspace != $1.workspace {
                return $0.workspace.localizedStandardCompare($1.workspace) == .orderedAscending
            }
            if $0.app != $1.app { return $0.app.localizedCaseInsensitiveCompare($1.app) == .orderedAscending }
            return $0.title < $1.title
        }
        state.items = items
        state.selected = state.selected.intersection(items.map(\.id))
        state.index = min(state.index, max(items.count - 1, 0))
    }

    func toggle(_ id: String) {
        if state.selected.contains(id) { state.selected.remove(id) } else { state.selected.insert(id) }
    }

    func toggleAll() {
        let all = Set(state.items.map(\.id))
        state.selected = state.selected == all ? [] : all
    }

    func toggleScope() {
        state.allWorkspaces.toggle()
        Task { @MainActor in await self.reload() }
    }

    func closeSelected() {
        let chosen = state.items.filter { state.selected.contains($0.id) }
        guard !chosen.isEmpty else { NSSound.beep(); return }
        let wholeWorkspace = !state.allWorkspaces && chosen.count == state.items.count
        let wsID = state.closingWorkspaceID
        let scope = state.workspace
        let endHerdr = wholeWorkspace && !state.herdr.isEmpty && state.closeHerdr
        hide()
        // Closing the workspace keeps herdr's panes; closing single windows ends them.
        if wholeWorkspace && wsID != nil { Herdr.keepPanes() }
        Task { @MainActor in
            if endHerdr, let id = wsID { self.model.closeHerdr(id) }
            for w in chosen { _ = await Shell.aerospace(["close", "--window-id", w.id]) }
            if wholeWorkspace, let id = wsID { self.model.forgetLaunch(id, on: scope) }
            self.model.refreshSoon()
        }
    }

    func quitSelectedApps() {
        let bundles = Set(state.items.filter { state.selected.contains($0.id) }.map(\.bundle))
            .subtracting(Self.neverQuit)
        guard !bundles.isEmpty else { NSSound.beep(); return }
        hide()
        Herdr.keepPanes()
        for b in bundles {
            NSRunningApplication.runningApplications(withBundleIdentifier: b).forEach { $0.terminate() }
        }
        model.refreshSoon()
    }

    private func move(_ delta: Int) {
        let n = state.items.count
        guard n > 0 else { return }
        state.index = (state.index + delta + n) % n
    }

    private func installMonitor() {
        if monitor != nil { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            let cmd = event.modifierFlags.contains(.command)
            switch event.keyCode {
            case 53: self.hide(); return nil                                    // esc
            case 125: self.move(1); return nil                                  // down
            case 126: self.move(-1); return nil                                 // up
            case 49:                                                            // space
                if self.state.items.indices.contains(self.state.index) {
                    self.toggle(self.state.items[self.state.index].id)
                }
                return nil
            case 36, 76:                                                        // ↩ close, ⌘↩ quit apps
                if cmd { self.quitSelectedApps() } else { self.closeSelected() }
                return nil
            case 0 where cmd: self.toggleAll(); return nil                     // ⌘A
            case 48: self.toggleScope(); return nil                             // tab
            default: return event
            }
        }
    }

    private func makePanel() -> LauncherPanel {
        let p = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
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
        let host = NSHostingView(rootView: AnyView(CloserView(controller: self).environmentObject(state)))
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        p.contentView = host
        panel = p
        return p
    }

    nonisolated func windowDidResignKey(_ notification: Notification) {
        Task { @MainActor in
            if Date().timeIntervalSince(self.shownAt) < 0.4 {
                self.panel?.makeKeyAndOrderFront(nil)
                return
            }
            self.hide()
        }
    }
}

struct CloserView: View {
    let controller: CloserController
    @EnvironmentObject private var state: CloserState

    init(controller: CloserController) { self.controller = controller }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "xmark.rectangle")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(state.heading).font(.system(size: 16, weight: .semibold))
                Spacer()
                Picker("", selection: Binding(get: { state.allWorkspaces },
                                              set: { v in if v != state.allWorkspaces { controller.toggleScope() } })) {
                    Text(state.workspace.isEmpty ? "This workspace" : "Workspace \(state.workspace)").tag(false)
                    Text("All").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .frame(height: 52)

            Divider().opacity(0.6)

            if state.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(.tertiary)
                    Text("No windows here").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(state.items.enumerated()), id: \.element.id) { i, w in
                                CloserRow(item: w,
                                          checked: state.selected.contains(w.id),
                                          current: i == state.index,
                                          showWorkspace: state.allWorkspaces)
                                    .id(w.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { state.index = i; controller.toggle(w.id) }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: state.index) { i in
                        if state.items.indices.contains(i) { proxy.scrollTo(state.items[i].id) }
                    }
                }
            }

            if !state.herdr.isEmpty && !state.allWorkspaces {
                Divider().opacity(0.6)
                Toggle("Also close herdr workspace “\(state.herdr)” (ends its agents)", isOn: $state.closeHerdr)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .disabled(state.selected.count != state.items.count)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
            }

            Divider().opacity(0.6)
            HStack(spacing: 12) {
                KeyHint(key: "space", label: "Select")
                KeyHint(key: "⌘A", label: "All")
                KeyHint(key: "tab", label: "Scope")
                Spacer()
                Button("Quit Apps") { controller.quitSelectedApps() }
                    .disabled(state.selected.isEmpty)
                    .help("Quit the apps of the selected windows (⌘↩)")
                Button(state.selected.count == 1 ? "Close 1 Window" : "Close \(state.selected.count) Windows") {
                    controller.closeSelected()
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.selected.isEmpty)
                .help("Close the selected windows (↩)")
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .frame(height: 40)
        }
        .frame(width: 560, height: 420)
        .background(VisualEffect(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

struct CloserRow: View {
    let item: WindowItem
    let checked: Bool
    let current: Bool
    let showWorkspace: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(checked ? Color.accentColor : Color.secondary)
            AppIcon(bundle: item.bundle).frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.app).font(.system(size: 13, weight: .medium))
                if !item.title.trimmed.isEmpty {
                    Text(item.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if showWorkspace { WorkspaceBadge(name: item.workspace) }
        }
        .padding(.horizontal, 10)
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(current ? Color.primary.opacity(0.08) : Color.clear)
        )
    }
}

struct AppIcon: View {
    let bundle: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "app").resizable().foregroundStyle(.secondary)
        }
    }
}

struct KeyHint: View {
    let key: String
    let label: String

    var body: some View {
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
