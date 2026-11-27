import Foundation
import AppKit

/// Loads workspace scripts from a folder and watches it for changes,
/// so edits made in your own editor show up immediately.
@MainActor
final class WorkspaceStore: ObservableObject {
    @Published private(set) var workspaces: [Workspace] = []
    @Published var lastError: String?
    private(set) var folder: URL

    private var source: DispatchSourceFileSystemObject?
    private var reloadTask: Task<Void, Never>?

    init(folder: URL) { self.folder = folder }

    func setFolder(_ url: URL) {
        folder = url
        ensureFolder()
        reload()
        watch()
    }

    func ensureFolder() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            lastError = "Can't create \(folder.path): \(error.localizedDescription)"
        }
    }

    func seedIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Prefs.Key.seeded) else { return }
        UserDefaults.standard.set(true, forKey: Prefs.Key.seeded)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard !files.contains(where: { $0.hasSuffix(".sh") }) else { return }
        try? write(Workspace.example(url: folder.appendingPathComponent("example.sh")))
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let loaded = urls
            .filter { $0.pathExtension == "sh" }
            .compactMap { url -> Workspace? in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return Workspace.parse(text, url: url)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if loaded != workspaces { workspaces = loaded }
    }

    func watch() {
        source?.cancel()
        source = nil
        let fd = Darwin.open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend], queue: .main)
        src.setEventHandler { [weak self] in
            Task { @MainActor in self?.scheduleReload() }
        }
        src.setCancelHandler { Darwin.close(fd) }
        src.resume()
        source = src
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }

    private func write(_ ws: Workspace) throws {
        try ws.serialized().write(to: ws.fileURL, atomically: true, encoding: .utf8)
        chmod(ws.fileURL.path, 0o755)
    }

    func save(_ ws: Workspace) {
        do {
            try write(ws)
            lastError = nil
            reload()
        } catch {
            lastError = "Couldn't save \(ws.fileURL.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func create(name: String) -> Workspace? {
        ensureFolder()
        let slug = name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        let base = slug.isEmpty ? "workspace" : slug
        var url = folder.appendingPathComponent(base + ".sh")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)-\(n).sh"); n += 1
        }
        let ws = Workspace.template(name: name, url: url)
        save(ws)
        return workspaces.first { $0.id == ws.id } ?? ws
    }

    func duplicate(_ ws: Workspace) -> Workspace? {
        guard var copy = create(name: ws.name + " Copy") else { return nil }
        let url = copy.fileURL
        copy = ws
        copy.fileURL = url
        copy.name = ws.name + " Copy"
        copy.hotkey = ""
        copy.isArchived = false
        save(copy)
        return copy
    }

    func trash(_ ws: Workspace) {
        do {
            try FileManager.default.trashItem(at: ws.fileURL, resultingItemURL: nil)
            reload()
        } catch {
            lastError = "Couldn't move to Trash: \(error.localizedDescription)"
        }
    }
}
