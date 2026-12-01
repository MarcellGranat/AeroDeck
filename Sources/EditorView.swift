import AppKit
import SwiftUI

struct EditorView: View {
    let workspace: Workspace
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: WorkspaceStore
    @EnvironmentObject private var runner: Runner
    @AppStorage(Prefs.Key.showLog) private var showLog = true

    @State private var draft: Workspace
    @State private var base: Workspace

    init(workspace: Workspace) {
        self.workspace = workspace
        _draft = State(initialValue: workspace)
        _base = State(initialValue: workspace)
    }

    private var dirty: Bool { draft != base }
    private var run: RunState? { runner.states[workspace.id] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            fields
            Divider()
            scriptSection
            if showLog {
                Divider()
                logSection
            }
        }
        .toolbar { toolbarContent }
        .navigationTitle(draft.name.isEmpty ? "Untitled" : draft.name)
        .navigationSubtitle(workspace.fileURL.path.abbreviatingTilde + (dirty ? " — Edited" : ""))
        .onChange(of: workspace) { newValue in
            // External edit (or our own save): adopt it unless we have unsaved changes.
            if draft == base { draft = newValue }
            draft.isArchived = newValue.isArchived   // changed outside the form: never revert it
            base = newValue
        }
        .onDisappear { if dirty { store.save(draft) } }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Menu {
                ForEach(Workspace.iconChoices, id: \.self) { sym in
                    Button { draft.icon = sym } label: { Label(sym, systemImage: sym) }
                }
            } label: {
                WorkspaceIcon(symbol: draft.icon, size: 40)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose an icon")

            VStack(alignment: .leading, spacing: 2) {
                TextField("Workspace name", text: $draft.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20, weight: .semibold))
                statusLine
            }
            Spacer()
            HStack(spacing: 0) {
                ForEach(QuickApp.allCases) { app in
                    Button { newWindow(app) } label: {
                        Image(systemName: app.symbol).frame(width: 22)
                    }
                    .help("New \(app.rawValue) window on this workspace")
                }
                Button { model.closeWorkspace(draft.id) } label: {
                    Image(systemName: "xmark.rectangle").frame(width: 22)
                }
                .help("Close this workspace: pick from its windows, all preselected")
            }
            Button { model.setArchived(workspace.id, !workspace.isArchived) } label: {
                Image(systemName: workspace.isArchived ? "tray.and.arrow.up" : "archivebox").frame(width: 22)
            }
            .help(workspace.isArchived ? "Unarchive: show in the launcher again" : "Archive: keep it, but hide it from the launcher")
            Button { launch() } label: {
                Label("Launch", systemImage: "play.fill")
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .help("Switch to the workspace and run the script (⌘R)")
        }
        .controlSize(.large)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var statusLine: some View {
        HStack(spacing: 6) {
            if let r = run, r.running {
                ProgressView().controlSize(.mini)
                Text("Running…").foregroundStyle(.secondary)
                Button("Stop") { runner.stop(workspace.id) }.buttonStyle(.link)
            } else if let r = run, let code = r.exitCode {
                Image(systemName: code == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(code == 0 ? Color.green : Color.orange)
                Text(code == 0 ? "Last \(r.title.lowercased()) succeeded" : "Last \(r.title.lowercased()) exited with \(code)")
                    .foregroundStyle(.secondary)
            } else {
                Text(draft.aerospaceWorkspace.trimmed.isEmpty
                     ? "Opens on the first empty AeroSpace workspace"
                     : (draft.isDynamicTarget
                        ? "Opens on the first empty of \(draft.aerospaceWorkspace)"
                        : "AeroSpace workspace \(draft.aerospaceWorkspace)"))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    // MARK: Fields

    private var fields: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                label("Workspace")
                HStack(spacing: 6) {
                    TextField("first empty", text: $draft.aerospaceWorkspace)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                        .help("Empty: first empty AeroSpace workspace. \"1\": always workspace 1. \"2,3,4\": first empty of those.")
                    if !model.aerospaceWorkspaces.isEmpty {
                        Menu {
                            ForEach(model.aerospaceWorkspaces, id: \.self) { name in
                                Button(name) { draft.aerospaceWorkspace = name }
                            }
                        } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Pick an existing AeroSpace workspace")
                    }
                    Spacer().frame(width: 16)
                    label("Shortcut")
                    HotkeyField(value: $draft.hotkey, placeholder: "None")
                    Spacer()
                }
            }
            GridRow {
                label("Type")
                HStack(spacing: 8) {
                    Picker("", selection: $draft.isTemplate) {
                        Text("Fixed").tag(false)
                        Text("Template").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Text(draft.isTemplate ? "Reusable: every launch opens another one"
                                          : "Open once: launching again reopens it in place")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            GridRow {
                label("Folder")
                HStack(spacing: 6) {
                    TextField("~/projects/app", text: $draft.directory)
                        .textFieldStyle(.roundedBorder)
                    Button("Choose…") { chooseFolder() }
                }
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Toggle("Open a Ghostty window in this folder on launch", isOn: $draft.openGhostty)
                    .toggleStyle(.checkbox)
            }
            GridRow {
                label("Obsidian vault")
                HStack(spacing: 6) {
                    TextField("none", text: $draft.vault)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .help("New Obsidian windows on this workspace show this vault")
                    if !vaultNames.isEmpty {
                        Menu {
                            Button("None") { draft.vault = "" }
                            Divider()
                            ForEach(vaultNames, id: \.self) { name in
                                Button(name) { draft.vault = name }
                            }
                        } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Pick one of Obsidian's vaults")
                    }
                    Toggle("Open it on launch", isOn: $draft.openVault)
                        .toggleStyle(.checkbox)
                        .disabled(draft.vault.trimmed.isEmpty)
                    Spacer()
                }
            }
            GridRow {
                label("Herdr workspace")
                HStack(spacing: 6) {
                    TextField("none", text: $draft.herdr)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .help("On launch, open a window for each of its terminals, without the herdr sidebar")
                    label("on")
                    TextField("this Mac", text: $draft.herdrMachine)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        .help("Name of a saved herdr machine (herdr machine list)")
                    Spacer()
                }
            }
            GridRow {
                label("If it has windows")
                HStack(spacing: 8) {
                    Picker("", selection: $draft.existing) {
                        ForEach(Workspace.ExistingPolicy.allCases) { p in
                            Text(p.label).tag(p.rawValue)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    if draft.existing == Workspace.ExistingPolicy.move.rawValue {
                        TextField("first empty", text: $draft.moveTo)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                            .help("AeroSpace workspace to move them to. Leave empty for the first empty workspace.")
                    }
                    Spacer()
                }
                .help("What to do with windows already on this AeroSpace workspace when you launch it")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    /// Vaults Obsidian knows about, from its own list.
    private var vaultNames: [String] {
        struct Config: Decodable {
            struct Vault: Decodable { let path: String }
            let vaults: [String: Vault]
        }
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("obsidian/obsidian.json")
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(Config.self, from: data) else { return [] }
        return config.vaults.values.map { URL(fileURLWithPath: $0.path).lastPathComponent }.sorted()
    }

    private func label(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary).lineLimit(1).fixedSize().gridColumnAlignment(.trailing)
    }

    // MARK: Script

    private var scriptSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Script", systemImage: "scroll")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Section("Terminals") {
                        Button("Ghostty window in project folder") { insert(#"ad_ghostty "$AERODECK_DIR""#) }
                        Button("Ghostty window running a command") { insert(#"ad_ghostty "$AERODECK_DIR" "npm run dev""#) }
                        Button("Claude Code session") { insert(#"ad_claude "$AERODECK_DIR""#) }
                        Button("Claude Code (continue last session)") { insert(#"ad_claude "$AERODECK_DIR" --continue"#) }
                    }
                    Section("Apps") {
                        Button("Obsidian vault") { insert(#"ad_obsidian "My Vault""#) }
                        Button("Herdr workspace terminals") { insert(#"ad_herdr "name""#) }
                        Button("New window of an app") { insert("ad_open Safari") }
                        Button("Move all windows of an app here") { insert("ad_move_all Safari") }
                        Button("New Claude chat (native app)") { insert("ad_link claude://claude.ai/new") }
                        Button("New ChatGPT chat (native app)") { insert("ad_link codex://new") }
                        Button("Safari tab on this workspace") { insert("ad_safari \"https://\"") }
                        Button("Open a URL") { insert("ad_url \"https://github.com\"") }
                    }
                    Section("AeroSpace") {
                        Button("Tiles layout") { insert("ad_layout tiles") }
                        Button("Accordion layout") { insert("ad_layout accordion") }
                        Button("Raw aerospace command") { insert("aero balance-sizes") }
                    }
                } label: {
                    Label("Insert", systemImage: "plus.square.on.square")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Button { NSWorkspace.shared.activateFileViewerSelecting([workspace.fileURL]) } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("Reveal script in Finder")
                Button { openInEditor() } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.borderless)
                    .help("Open the script in your default text editor")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            CodeEditor(text: $draft.body)
                .frame(minHeight: 140)
        }
    }

    private var logSection: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Output", systemImage: "text.alignleft")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { runner.clearLog(workspace.id) }
                    .buttonStyle(.borderless)
                    .disabled((run?.log ?? "").isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 5)
            LogView(text: run?.log ?? "")
                .frame(height: 130)
                .background(Color.primary.opacity(0.03))
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { save() } label: { Label("Save", systemImage: "square.and.arrow.down") }
                .keyboardShortcut("s")
                .disabled(!dirty)
                .help("Save (⌘S)")
            Toggle(isOn: $showLog) { Label("Output", systemImage: "rectangle.bottomthird.inset.filled") }
                .help("Show script output")
        }
    }

    // MARK: Actions

    private func save() {
        store.save(draft)
        base = draft
    }

    private func launch() {
        if dirty { save() }
        model.launch(draft.id)
    }

    private func newWindow(_ app: QuickApp) {
        if dirty { save() }
        model.newWindow(app, in: draft.id)
    }

    private func insert(_ line: String) {
        var b = draft.body
        if !b.isEmpty && !b.hasSuffix("\n") { b += "\n" }
        draft.body = b + line + "\n"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        let current = draft.expandedDirectory
        if !current.isEmpty { panel.directoryURL = URL(fileURLWithPath: current) }
        if panel.runModal() == .OK, let url = panel.url {
            draft.directory = url.path.abbreviatingTilde
        }
    }

    private func openInEditor() {
        if dirty { save() }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-t", workspace.fileURL.path]
        try? p.run()
    }
}
