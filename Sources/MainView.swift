import AppKit
import SwiftUI

struct MainView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: WorkspaceStore
    @EnvironmentObject private var runner: Runner
    @Environment(\.openWindow) private var openWindow
    @State private var confirmDelete: Workspace?

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                ForEach(store.workspaces.filter { !$0.isArchived }) { row($0) }
                if store.workspaces.contains(where: \.isArchived) {
                    Section("Archived") {
                        ForEach(store.workspaces.filter(\.isArchived)) { row($0) }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
            .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
        } detail: {
            if let ws = model.selectedWorkspace {
                EditorView(workspace: ws).id(ws.id)
            } else {
                emptyState
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.newWorkspace() } label: { Label("New Workspace", systemImage: "plus") }
                    .help("New workspace (⌘N)")
            }
        }
        .alert("Move “\(confirmDelete?.name ?? "")” to the Trash?", isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let ws = confirmDelete { store.trash(ws); model.selection = store.workspaces.first?.id }
                confirmDelete = nil
            }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("The script file \(confirmDelete?.fileURL.lastPathComponent ?? "") will be moved to the Trash.")
        }
        .onAppear {
            model.openMainWindowAction = { openWindow(id: "main") }
        }
    }

    private func row(_ ws: Workspace) -> some View {
        SidebarRow(ws: ws,
                   running: runner.isRunning(ws.id),
                   shown: model.displayWorkspace(ws),
                   focused: !model.displayWorkspace(ws).isEmpty && model.displayWorkspace(ws) == model.focusedWorkspace,
                   windows: model.windowCounts[model.displayWorkspace(ws)] ?? 0)
            .tag(ws.id)
            .contextMenu {
                Button("Launch") { model.launch(ws.id) }
                ForEach(QuickApp.allCases) { app in
                    Button("New \(app.rawValue) Window Here") { model.newWindow(app, in: ws.id) }
                }
                Button("Close Workspace…") { model.closeWorkspace(ws.id) }
                Divider()
                Button("Duplicate") { if let d = store.duplicate(ws) { model.selection = d.id } }
                Button(ws.isArchived ? "Unarchive" : "Archive") { model.setArchived(ws.id, !ws.isArchived) }
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([ws.fileURL]) }
                Divider()
                Button("Move to Trash…", role: .destructive) { confirmDelete = ws }
            }
    }

    private var statusBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let err = model.aerospaceStatus {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
            if let err = store.lastError {
                Label(err, systemImage: "xmark.octagon.fill")
                    .font(.caption).foregroundStyle(.red).lineLimit(3)
            }
            if !model.hotkeyConflicts.isEmpty {
                Label("Shortcut in use elsewhere: " + model.hotkeyConflicts.joined(separator: ", "),
                      systemImage: "command.circle")
                    .font(.caption).foregroundStyle(.orange).lineLimit(3)
            }
            HStack(spacing: 8) {
                Circle()
                    .fill(model.aerospaceStatus == nil ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(model.focusedWorkspace.map { "AeroSpace · on \($0)" } ?? "AeroSpace")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { model.toggleLauncher() } label: {
                    Text(KeyCombo.display(Prefs.launcherHotkey) ?? "Launcher")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
                .help("Open the launcher")
                Button { model.ghosttyInFocused() } label: { Image(systemName: "terminal") }
                    .buttonStyle(.borderless)
                    .help("New Ghostty window on the focused AeroSpace workspace")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.3.group")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No workspace selected").font(.title3.weight(.medium))
            Text("A workspace is a bash script that sets up a project:\nAeroSpace workspace, apps, terminals, Claude Code…")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("New Workspace") { model.newWorkspace() }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SidebarRow: View {
    let ws: Workspace
    let running: Bool
    let shown: String
    let focused: Bool
    let windows: Int

    var body: some View {
        HStack(spacing: 9) {
            WorkspaceIcon(symbol: ws.icon, size: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(ws.name).lineLimit(1)
                if windows > 0 {
                    Text(windows == 1 ? "1 window" : "\(windows) windows")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if running { ProgressView().controlSize(.mini) }
            WorkspaceBadge(name: shown, focused: focused, dynamic: ws.isDynamicTarget)
        }
        .padding(.vertical, 2)
    }
}
