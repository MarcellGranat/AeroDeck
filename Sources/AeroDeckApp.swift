import AppKit
import SwiftUI

@main
struct AeroDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = AppModel.shared
    @AppStorage(Prefs.Key.showMenuBar) private var showMenuBar = Prefs.Default.showMenuBar

    var body: some Scene {
        Window("AeroDeck", id: "main") {
            MainView()
                .environmentObject(model)
                .environmentObject(model.store)
                .environmentObject(model.runner)
                .frame(minWidth: 720, minHeight: 460)
        }
        .defaultSize(width: 900, height: 600)
        .handlesExternalEvents(matching: [])   // links must not open this window
        .commands { AppCommands(model: model) }

        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarContent()
                .environmentObject(model)
                .environmentObject(model.store)
        } label: {
            if model.marks.isEmpty {
                Image(systemName: "rectangle.3.group")
            } else {
                Image(nsImage: WorkspaceMark.image(model.marks))
            }
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        LinkRouter.open(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Not `flag`: the focus outline is a visible window too.
        if !sender.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            AppModel.shared.showMainWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct AppCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Workspace") { model.newWorkspace() }
                .keyboardShortcut("n")
        }
        CommandMenu("Workspace") {
            Button("Launch") { model.launchSelected() }
                .keyboardShortcut("r")
                .disabled(model.selection == nil)
            Button("New Ghostty Window Here") { model.ghosttySelected() }
                .keyboardShortcut("t")
                .disabled(model.selection == nil)
            Button("New Safari Window Here") { model.newWindowSelected(.safari) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.selection == nil)
            Button("New Obsidian Window Here") { model.newWindowSelected(.obsidian) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(model.selection == nil)
            Button("Close Workspace…") { model.closeSelectedWorkspace() }
                .keyboardShortcut("w", modifiers: [.command, .option])
                .disabled(model.selection == nil)
            Divider()
            Button("Show Launcher") { model.toggleLauncher() }
                .keyboardShortcut("k")
            ForEach(QuickApp.allCases) { app in
                Button("New \(app.rawValue) on Focused Workspace") { model.newWindowOnFocused(app) }
            }
            Button("Close Windows…") { model.showCloser() }
            Divider()
            Button("Reload Scripts") {
                model.store.reload()
                model.refreshStatus()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Reveal Scripts Folder") { NSWorkspace.shared.open(model.store.folder) }
        }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: WorkspaceStore

    var body: some View {
        let linked = model.marks.filter { $0.state != nil }
        if !linked.isEmpty {
            ForEach(linked, id: \.number) { m in
                Text("[\(m.number)] \(m.name ?? ""): \(m.state?.rawValue ?? "")")
            }
            Divider()
        }
        if store.workspaces.isEmpty {
            Text("No workspaces")
        }
        ForEach(store.workspaces) { ws in
            Button {
                model.activate(ws.id)
            } label: {
                let ae = ws.aerospaceWorkspace.isEmpty ? "" : "  [\(ws.aerospaceWorkspace)]"
                let hk = KeyCombo.display(ws.hotkey).map { "   \($0)" } ?? ""
                Text(ws.name + ae + hk)
            }
        }
        Divider()
        ForEach(QuickApp.allCases) { app in
            Button("New \(app.rawValue) on Focused Workspace") { model.newWindowOnFocused(app) }
        }
        Button("Close Windows…") { model.showCloser() }
        Button("Show Launcher") { model.toggleLauncher() }
        Divider()
        Button("Open AeroDeck…") { model.showMainWindow() }
        if #available(macOS 14.0, *) {
            SettingsLink { Text("Settings…") }
                .keyboardShortcut(",")
        } else {
            Button("Settings…") {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",")
        }
        Divider()
        Text("AeroDeck \(appVersion)")
        Button("Quit AeroDeck") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
