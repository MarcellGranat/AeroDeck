import Foundation

enum Shell {
    /// Run a command and capture combined stdout+stderr.
    static func capture(_ exe: String, _ args: [String], env: [String: String]) async -> (Int32, String) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                if exe.hasPrefix("/") {
                    p.executableURL = URL(fileURLWithPath: exe)
                    p.arguments = args
                } else {
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    p.arguments = [exe] + args
                }
                p.environment = env
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(returning: (-1, error.localizedDescription)); return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: (p.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }

    static func aerospace(_ args: [String]) async -> (Int32, String) {
        await capture(Env.aerospacePath, args, env: Env.base())
    }
}

/// Apps that get a "new window here" action (launcher, shortcuts, menu bar).
enum QuickApp: String, CaseIterable, Identifiable {
    case ghostty = "Ghostty", safari = "Safari", obsidian = "Obsidian"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .ghostty: return "terminal"
        case .safari: return "safari"
        case .obsidian: return "book.closed"
        }
    }
}

struct RunState: Equatable {
    var title = ""
    var running = false
    var exitCode: Int32?
    var log = ""
    var startedAt: Date?
}

/// Runs workspace scripts and keeps their output for the log panel.
@MainActor
final class Runner: ObservableObject {
    @Published private(set) var states: [String: RunState] = [:]
    private var processes: [String: Process] = [:]

    static let focusedKey = "__focused__"

    func isRunning(_ id: String) -> Bool { states[id]?.running == true }
    var isBusy: Bool { states.values.contains { $0.running } }

    /// Switch to the AeroSpace workspace, optionally open Ghostty, then run the script.
    func launch(_ ws: Workspace, preface: String = "") {
        var script = "source \"$AERODECK_LIB\" || exit 1\n"
        script += "ad_log \"launching $AERODECK_NAME → workspace ${AERODECK_WORKSPACE:-(current)}\"\n"
        script += "ad_focus\n"
        // First and in the foreground: two Ghostty openers at once could claim the same window.
        if !ws.herdr.trimmed.isEmpty { script += "ad_herdr\n" }
        if ws.openGhostty { script += "ad_ghostty &\n" }
        if ws.openVault && !ws.vault.trimmed.isEmpty { script += "ad__vault_here &\n" }
        script += "source \"$AERODECK_FILE\"\n"
        script += "wait\n"
        run(key: ws.id, title: "Launch", script: script, env: Env.forWorkspace(ws),
            cwd: ws.directory.isEmpty ? Env.home : ws.expandedDirectory, preface: preface)
    }

    /// New window of a quick app (Ghostty / Safari / Obsidian) on the workspace in `env`.
    func newWindow(_ app: QuickApp, env: [String: String], cwd: String, key: String) {
        let script = """
        source "$AERODECK_LIB" || exit 1
        ad_focus
        ad_open \(app.rawValue) && ad_log "opened a new \(app.rawValue) window on workspace ${AERODECK_WORKSPACE:-(current)}"
        """
        run(key: key, title: app.rawValue, script: script, env: env, cwd: cwd)
    }

    func stop(_ key: String) {
        processes[key]?.terminate()
    }

    func clearLog(_ key: String) {
        states[key]?.log = ""
    }

    private func run(key: String, title: String, script: String, env: [String: String], cwd: String,
                     preface: String = "") {
        var state = states[key] ?? RunState()
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        if !state.log.isEmpty { state.log += "\n" }
        state.log += "── \(title) · \(stamp) ──\n" + preface
        state.title = title
        state.running = true
        state.exitCode = nil
        state.startedAt = Date()
        states[key] = state

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", script]
        p.environment = env
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue {
            p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        } else {
            append(key, "[aerodeck] folder \(cwd) doesn't exist; running from ~\n")
            p.currentDirectoryURL = URL(fileURLWithPath: Env.home)
        }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self?.append(key, text) }
        }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            Task { @MainActor in self?.finish(key, code) }
        }

        do {
            try p.run()
            processes[key] = p
        } catch {
            append(key, "[aerodeck] failed to start bash: \(error.localizedDescription)\n")
            finish(key, -1)
        }
    }

    private func append(_ key: String, _ text: String) {
        var s = states[key] ?? RunState()
        s.log += text
        if s.log.count > 60_000 { s.log = String(s.log.suffix(40_000)) }
        states[key] = s
    }

    private func finish(_ key: String, _ code: Int32) {
        processes[key] = nil
        var s = states[key] ?? RunState()
        s.running = false
        s.exitCode = code
        if code != 0 { s.log += "[aerodeck] exited with code \(code)\n" }
        states[key] = s
    }
}
