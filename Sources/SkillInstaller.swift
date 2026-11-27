import SwiftUI

/// Copies the bundled `aerodeck-workspace` agent skill into an agent's skills folder.
enum AgentSkill {
    static let name = "aerodeck-workspace"

    static let targets: [(label: String, folder: String)] = [
        ("Claude Code", "~/.claude/skills"),
        ("Codex and other agents", "~/.agents/skills"),
    ]

    enum Status {
        case missing, installed, differs
        case linked   // a symlink the user manages (e.g. into dotfiles): never touched
    }

    static var source: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("skills/\(name)", isDirectory: true)
    }

    static func destination(in folder: String) -> URL {
        URL(fileURLWithPath: folder.expandingTilde, isDirectory: true).appendingPathComponent(name)
    }

    static func status(in folder: String) -> Status {
        let path = destination(in: folder).path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return .missing }
        if attributes[.type] as? FileAttributeType == .typeSymbolicLink { return .linked }
        guard let source else { return .differs }
        return FileManager.default.contentsEqual(atPath: source.path, andPath: path) ? .installed : .differs
    }

    /// An existing different copy goes to the Trash first.
    static func install(in folder: String) throws {
        guard let source, status(in: folder) != .linked else { return }
        let target = destination(in: folder)
        let files = FileManager.default
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: target.path) { try files.trashItem(at: target, resultingItemURL: nil) }
        try files.copyItem(at: source, to: target)
    }
}

struct AgentSkillSection: View {
    @State private var refresh = 0
    @State private var failure: String?

    var body: some View {
        Section {
            ForEach(AgentSkill.targets, id: \.folder) { target in
                row(target.label, target.folder, AgentSkill.status(in: target.folder))
            }
            .id(refresh)
            if let failure {
                Text(failure).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
        } header: {
            Text("Agent skill")
        } footer: {
            Text("Lets your coding agent create workspaces: ask it to “add this project to AeroDeck”.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { refresh += 1 }
    }

    private func row(_ label: String, _ folder: String, _ status: AgentSkill.Status) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                Text("\(folder)/\(AgentSkill.name)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch status {
            case .missing:
                Button("Install") { install(folder) }
            case .installed:
                Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .differs:
                Button("Replace") { install(folder) }
                    .help("A different version is there. It is moved to the Trash first.")
            case .linked:
                Text("Linked (left as is)").foregroundStyle(.secondary)
            }
        }
    }

    private func install(_ folder: String) {
        do {
            try AgentSkill.install(in: folder)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        refresh += 1
    }
}
