import AppKit
import ApplicationServices
import SwiftUI

/// From Resources/Info.plist, the only place the number is written.
let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            ShortcutSettings().tabItem { Label("Shortcuts", systemImage: "command") }
            IntegrationSettings().tabItem { Label("Integrations", systemImage: "puzzlepiece.extension") }
            HelperReference().tabItem { Label("Helpers", systemImage: "book") }
        }
        .frame(width: 540)
        .frame(minHeight: 380)
        .onAppear { NSApp.activate(ignoringOtherApps: true) }   // also when hidden from the Dock
    }
}

private struct GeneralSettings: View {
    @AppStorage(Prefs.Key.appearance) private var appearance = Prefs.Default.appearance
    @AppStorage(Prefs.Key.showDockIcon) private var showDockIcon = Prefs.Default.showDockIcon
    @AppStorage(Prefs.Key.showMenuBar) private var showMenuBar = Prefs.Default.showMenuBar
    @AppStorage(Prefs.Key.workspacesFolder) private var folder = Prefs.Default.workspacesFolder
    @AppStorage(Prefs.Key.compactWorkspaces) private var compact = Prefs.Default.compactWorkspaces
    @AppStorage(Prefs.Key.agentStatus) private var agentStatus = Prefs.Default.agentStatus
    @AppStorage(Prefs.Key.focusBorder) private var focusBorder = Prefs.Default.focusBorder
    @AppStorage(Prefs.Key.focusBorderColor) private var borderColor = Prefs.Default.focusBorderColor
    @AppStorage(Prefs.Key.focusBorderWidth) private var borderWidth = Prefs.Default.focusBorderWidth

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)

            Toggle("Show in Dock", isOn: $showDockIcon)
                .help("Off: AeroDeck lives only in the menu bar (and the launcher shortcut)")
                .disabled(!showMenuBar && showDockIcon)
            Toggle("Show in menu bar", isOn: $showMenuBar)
                .disabled(!showDockIcon && showMenuBar)
                .help("Keep at least one of Dock or menu bar so you can reach the app")
            Toggle("Show AeroSpace workspaces in menu bar", isOn: $agentStatus)
                .disabled(!showMenuBar)
                .help("Instead of the icon. Herdr-linked ones show their agents: red blocked, yellow working, green done, grey idle")

            Section {
                Toggle("Close gaps between workspaces", isOn: $compact)
            } footer: {
                Text("When a numbered AeroSpace workspace becomes empty, later ones move down to fill it. Workspaces with a fixed number stay put.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Outline the focused window", isOn: $focusBorder)
                if focusBorder {
                    ColorPicker("Outline color", selection: outlineColor, supportsOpacity: false)
                    Stepper("Outline width: \(Int(borderWidth)) pt", value: $borderWidth, in: 1...10)
                }
            }

            Section {
                HStack {
                    TextField("Workspaces folder", text: $folder)
                    Button("Choose…") { choose() }
                    Button {
                        NSWorkspace.shared.open(Prefs.workspacesFolderURL)
                    } label: { Image(systemName: "folder") }
                    .help("Open in Finder")
                }
            } header: {
                Text("Workspace scripts")
            } footer: {
                Text("Each workspace is a .sh file in this folder. Point it at your dotfiles to keep them in git.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Version", value: appVersion)
            }
        }
        .formStyle(.grouped)
    }

    private var outlineColor: Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: borderColor) ?? .controlAccentColor) },
            set: { if let hex = NSColor($0).hex { borderColor = hex } })
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = Prefs.workspacesFolderURL
        if p.runModal() == .OK, let url = p.url { folder = url.path.abbreviatingTilde }
    }
}

private struct ShortcutSettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(Prefs.Key.launcherHotkey) private var launcher = Prefs.Default.launcherHotkey
    @AppStorage(Prefs.Key.ghosttyHotkey) private var ghostty = Prefs.Default.ghosttyHotkey
    @AppStorage(Prefs.Key.safariHotkey) private var safari = Prefs.Default.safariHotkey
    @AppStorage(Prefs.Key.obsidianHotkey) private var obsidian = Prefs.Default.obsidianHotkey
    @AppStorage(Prefs.Key.closeHotkey) private var closeWindows = Prefs.Default.closeHotkey

    var body: some View {
        Form {
            Section {
                LabeledContent("Show launcher") { HotkeyField(value: $launcher) }
                LabeledContent("New Ghostty on focused workspace") { HotkeyField(value: $ghostty) }
                LabeledContent("New Safari on focused workspace") { HotkeyField(value: $safari) }
                LabeledContent("New Obsidian on focused workspace") { HotkeyField(value: $obsidian) }
                LabeledContent("Close windows (pick from a list)") { HotkeyField(value: $closeWindows) }
            } footer: {
                Text("These work from any app. Per-workspace shortcuts are set in each workspace.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !model.hotkeyConflicts.isEmpty {
                Section("Couldn't register") {
                    ForEach(model.hotkeyConflicts, id: \.self) { Text($0).foregroundStyle(.orange) }
                }
            }
            Section("In the launcher") {
                LabeledContent("Open (fixed: go there; template: new one)", value: "↩")
                LabeledContent("Close its windows and reopen in place", value: "⌥↩")
                LabeledContent("New Ghostty / Safari / Obsidian window there", value: "⌘↩  ⌘S  ⌘O")
                LabeledContent("Close workspace (all its windows preselected)", value: "⌘W  or  ✕")
                LabeledContent("Edit workspace", value: "⌘E")
                LabeledContent("Move selection", value: "↑ ↓  or  ⌃N ⌃P")
            }
        }
        .formStyle(.grouped)
    }
}

private struct IntegrationSettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(Prefs.Key.aerospacePath) private var aerospacePath = Prefs.Default.aerospacePath
    @AppStorage(Prefs.Key.ghosttyApp) private var ghosttyApp = Prefs.Default.ghosttyApp
    @AppStorage(Prefs.Key.extraPath) private var extraPath = Prefs.Default.extraPath
    @State private var testResult: String?
    @State private var copied = false
    @State private var axTrusted = AXIsProcessTrusted()

    private let snippet = """
    [[on-window-detected]]
    if.app-id = 'dev.aerodeck.AeroDeck'
    run = 'layout floating'
    """

    var body: some View {
        Form {
            Section("AeroSpace") {
                TextField("aerospace binary", text: $aerospacePath, prompt: Text(autoDetected))
                HStack {
                    Button("Test connection") { test() }
                    if let r = testResult {
                        Text(r).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                    }
                }
            }
            Section {
                HStack {
                    Image(systemName: axTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(axTrusted ? Color.green : Color.orange)
                    Text(axTrusted ? "Accessibility allowed" : "Accessibility needed for new app windows")
                    Spacer()
                    Button(axTrusted ? "Open Settings" : "Grant…") { requestAccessibility() }
                    Button { axTrusted = AXIsProcessTrusted() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .help("Re-check")
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("ad_open presses an app's “New Window” menu item, which needs Accessibility. After rebuilding AeroDeck, toggle it off and on again in that list.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LinkSection()
            AgentSkillSection()
            Section {
                Text(snippet)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(copied ? "Copied" : "Copy snippet") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(snippet, forType: .string)
                    copied = true
                }
            } header: {
                Text("Keep AeroDeck floating")
            } footer: {
                Text("Add this to ~/.aerospace.toml so AeroSpace doesn't tile AeroDeck's windows, then run `aerospace reload-config`.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                TextField("Ghostty app name", text: $ghosttyApp)
                TextField("Extra PATH entries", text: $extraPath, prompt: Text("~/bin:/opt/tools/bin"))
            } header: {
                Text("Scripts")
            } footer: {
                Text("Scripts run with /bin/bash. Homebrew, ~/.local/bin and ~/.cargo/bin are already on PATH.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func requestAccessibility() {
        if !AXIsProcessTrusted() {
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            axTrusted = AXIsProcessTrusted()
        }
    }

    private var autoDetected: String {
        let p = Prefs.aerospacePath.trimmed.isEmpty ? Env.aerospacePath : ""
        return p.isEmpty ? "auto-detect" : "auto: \(p)"
    }

    private func test() {
        testResult = "Checking…"
        Task { @MainActor in
            let (code, out) = await Shell.aerospace(["--version"])
            let (_, ws) = await Shell.aerospace(["list-workspaces", "--focused"])
            testResult = code == 0
                ? "✓ \(out.trimmed.components(separatedBy: "\n").first ?? "") · focused: \(ws.trimmed)"
                : "✗ \(out.trimmed)"
            model.refreshStatus()
        }
    }
}

private struct LinkSection: View {
    @AppStorage(Prefs.Key.linkApp) private var linkApp = Prefs.Default.linkApp
    @State private var isDefault = LinkRouter.isDefaultBrowser
    @State private var failure: String?
    private let browsers = LinkRouter.browsers()

    var body: some View {
        Section {
            HStack {
                Image(systemName: isDefault ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isDefault ? Color.green : Color.secondary)
                Text(isDefault ? "AeroDeck is the default browser" : "AeroDeck is not the default browser")
                Spacer()
                Button(isDefault ? "Stop" : "Make default…") { toggle() }
                    .help(isDefault ? "Make the app below the default browser again" : "macOS asks you to confirm")
                Button { isDefault = LinkRouter.isDefaultBrowser } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Re-check")
            }
            Picker("Forward links to", selection: $linkApp) {
                ForEach(browsers, id: \.id) { Text($0.name).tag($0.id) }
                if !browsers.contains(where: { $0.id == linkApp }) { Text(linkApp).tag(linkApp) }
            }
            if let failure {
                Text(failure).font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text("Links")
        } footer: {
            Text("Optional. As default browser, AeroDeck passes links on. With Safari they open on the focused AeroSpace workspace: a tab in its Safari window, or a new window. Other browsers get them unchanged.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isDefault = LinkRouter.isDefaultBrowser
        }
    }

    private func toggle() {
        let target = isDefault
            ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: linkApp)
            : Bundle.main.bundleURL
        guard let target else { failure = "\(linkApp) is not installed"; return }
        LinkRouter.makeDefault(target) { error in
            let message = error?.localizedDescription
            Task { @MainActor in
                failure = message
                isDefault = LinkRouter.isDefaultBrowser
            }
        }
    }
}

private struct HelperReference: View {
    private let rows: [(String, String)] = [
        ("ad_ghostty [dir] [cmd]", "New Ghostty window on this workspace; optional command keeps the shell open afterwards"),
        ("ad_claude [dir] [args]", "Ghostty window running `claude` (e.g. --continue)"),
        ("ad_obsidian <vault> [file]", "Open an Obsidian vault and move its window here"),
        ("ad_herdr <name> [machine]", "A Ghostty window for each terminal of a herdr workspace, without the sidebar"),
        ("ad_open <app> [args]", "Open a NEW window of an app (name or bundle id) on this workspace"),
        ("ad_ssh <host> <dir> [cmd]", "Ghostty window SSH'd into host, cd'd to dir, optionally running a command"),
        ("ad_is_host <name>", "True if this Mac's name contains name (e.g. ad_is_host studio)"),
        ("ad_safari [url]", "New Safari tab in the Safari window on this workspace, or a new Safari window here"),
        ("ad_link <url> [app]", "Open a deep link (claude://claude.ai/new, codex://new) and bring that app's window here"),
        ("ad_bring <app>", "Bring an app here, moving its existing windows if no new one opens"),
        ("ad_move_all <app>", "Move every window of an app here"),
        ("ad_move_title <app> <text>", "Move windows whose title contains text"),
        ("ad_url <url>", "Open a URL on this workspace (Safari: tab here or new window here)"),
        ("ad_layout <args>", "aerospace layout … (tiles, accordion, floating…)"),
        ("ad_focus [workspace]", "Switch AeroSpace to a workspace"),
        ("aero <args>", "Any aerospace command"),
        ("ad_log <msg>", "Print to the output panel"),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(rows, id: \.0) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.0).font(.system(size: 12, weight: .medium, design: .monospaced)).textSelection(.enabled)
                        Text(row.1).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Variables: $AERODECK_NAME, $AERODECK_WORKSPACE, $AERODECK_DIR, $AERODECK_FILE. Find bundle ids with `osascript -e 'id of app \"Safari\"'`.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }
}
