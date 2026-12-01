import AppKit

private struct HerdrWorkspaces: Decodable {
    struct Item: Decodable {
        let label: String
        let agent_status: String
    }
    struct Result: Decodable { let workspaces: [Item] }
    let result: Result
}

enum AgentStatus {
    static let interval: UInt64 = 4_000_000_000
    /// Remote machines are asked over SSH: much less often, and less still when slow.
    static let remoteInterval: TimeInterval = 30
    static let maximumPause: TimeInterval = 300
    static let slowFactor: Double = 10

    /// How long to leave a remote machine alone after a request that took `took` seconds.
    static func pause(after took: TimeInterval, answered: Bool) -> TimeInterval {
        let base = answered ? remoteInterval : remoteInterval * 4
        return min(max(base, took * slowFactor), maximumPause)
    }
    static let timeout = "30"   // seconds; a remote machine can take well over 10

    /// Run a command in its own process group and end the whole group when time is up:
    /// ending only herdr would leave the ssh it started connected.
    static let limitScript = """
        $t = shift; $p = fork; if (!$p) { setpgrp; exec @ARGV; exit 127 }
        $SIG{ALRM} = sub { kill 'TERM', -$p; sleep 2; kill 'KILL', -$p; exit 124 };
        alarm $t; waitpid $p, 0; exit($? >> 8)
        """

    /// Workspace name (without any "[n] " prefix) -> state, nil if herdr didn't answer.
    static func fetch(machine: String) async -> [String: AgentState]? {
        let herdr = ["herdr"] + (machine.isEmpty ? [] : ["--machine", machine]) + ["workspace", "list"]
        let (code, out) = await Shell.capture(
            "/usr/bin/perl", ["-e", limitScript, timeout] + herdr, env: Env.base())
        guard code == 0, let start = out.firstIndex(of: "{"),
              let list = try? JSONDecoder().decode(HerdrWorkspaces.self, from: Data(out[start...].utf8))
        else { return nil }
        return Dictionary(list.result.workspaces.map { item in
            (item.label.replacingOccurrences(of: #"^\[\d+\] "#, with: "", options: .regularExpression),
             AgentState(rawValue: item.agent_status) ?? .unknown)
        }, uniquingKeysWith: { first, _ in first })
    }
}

extension AppModel {
    /// AeroSpace reports focus and workspace changes; agent states have to be asked for.
    func watchAgents() {
        Task { @MainActor [weak self] in
            while true {
                guard let self else { return }
                self.updateAgentStates()
                await self.updateMarks()
                try? await Task.sleep(nanoseconds: AgentStatus.interval)
            }
        }
        watchAeroSpaceEvents()
    }

    private func watchAeroSpaceEvents() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = [Env.aerospacePath, "subscribe", "--no-send-initial",
                       "focus-changed", "focused-workspace-changed", "window-detected"]
        p.environment = Env.base()
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            if h.availableData.isEmpty { h.readabilityHandler = nil; return }
            Task { @MainActor in await self?.updateMarks() }
        }
        p.terminationHandler = { [weak self] _ in   // AeroSpace restarted or isn't running
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: AgentStatus.interval)
                self?.watchAeroSpaceEvents()
            }
        }
        guard (try? p.run()) != nil else { return }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            if p.isRunning { p.terminate() }
        }
    }

    private var showsMarks: Bool { Prefs.agentStatus && Prefs.showMenuBar }

    /// Each machine on its own, so a slow one delays nobody. A missed answer keeps the last state.
    private func updateAgentStates() {
        guard showsMarks else { return }
        let linked = store.workspaces.filter { !$0.herdr.trimmed.isEmpty && !opened.numbers(of: $0.id).isEmpty }
        for machine in Set(linked.map { $0.herdrMachine.trimmed }) where !askingMachines.contains(machine) {
            // A workspace not asked about yet doesn't wait for the pause to end.
            let fresh = linked.contains { $0.herdrMachine.trimmed == machine && agentStates[$0.id] == nil }
            if let due = machineDue[machine], due > Date(), !(fresh && machineAnswers.contains(machine)) { continue }
            askingMachines.insert(machine)
            Task { @MainActor [weak self] in
                let started = Date()
                let states = await AgentStatus.fetch(machine: machine)
                guard let self else { return }
                self.askingMachines.remove(machine)
                if !machine.isEmpty {
                    let pause = AgentStatus.pause(after: Date().timeIntervalSince(started), answered: states != nil)
                    self.machineDue[machine] = Date().addingTimeInterval(pause)
                }
                if states == nil { self.machineAnswers.remove(machine) } else { self.machineAnswers.insert(machine) }
                guard let states else { return }
                for ws in linked where ws.herdrMachine.trimmed == machine {
                    self.agentStates[ws.id] = states[ws.herdr.trimmed] ?? .unknown
                }
                await self.updateMarks()
            }
        }
    }

    /// Occupied and focused AeroSpace workspaces, as AeroSpace's own menu bar item lists them.
    func updateMarks() async {
        var next: [WorkspaceMark] = []
        if showsMarks {
            let (code, focused) = await Shell.aerospace(["list-workspaces", "--focused"])
            let (listed, out) = await Shell.aerospace(
                ["list-workspaces", "--monitor", "all", "--empty", "no", "--format", "%{workspace}"])
            if code == 0 && listed == 0 {
                let current = focused.trimmed
                let numbers = Set(out.split(separator: "\n").map { String($0).trimmed } + [current])
                for number in numbers.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                    let ws = store.workspaces.first { opened.numbers(of: $0.id).contains(number) }
                    let linked = ws.map { !$0.herdr.trimmed.isEmpty } ?? false
                    next.append(WorkspaceMark(number: number, focused: number == current, name: ws?.name,
                                              state: linked ? ws.map { agentStates[$0.id] ?? .unknown } : nil,
                                              icon: ws?.icon))
                }
            }
        }
        if next != marks { marks = next }
    }
}
