import AppKit

/// Herdr's state of a workspace's agents.
enum AgentState: String {
    case blocked, working, done, idle, unknown

    var color: NSColor {
        switch self {
        case .blocked: return .systemRed
        case .working: return .systemYellow
        case .done: return .systemGreen
        case .idle, .unknown: return .systemGray
        }
    }
}

struct AgentBadge: Equatable {
    let number: String      // AeroSpace workspace
    let name: String
    let state: AgentState
}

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
    static let timeout = "10"   // seconds; an unreachable machine must not stall the rest

    /// Workspace name (without any "[n] " prefix) -> state, nil if herdr didn't answer.
    static func fetch(machine: String) async -> [String: AgentState]? {
        let herdr = ["herdr"] + (machine.isEmpty ? [] : ["--machine", machine]) + ["workspace", "list"]
        let (code, out) = await Shell.capture(
            "/usr/bin/perl", ["-e", "alarm shift; exec @ARGV", timeout] + herdr, env: Env.base())
        guard code == 0, let start = out.firstIndex(of: "{"),
              let list = try? JSONDecoder().decode(HerdrWorkspaces.self, from: Data(out[start...].utf8))
        else { return nil }
        return Dictionary(list.result.workspaces.map { item in
            (item.label.replacingOccurrences(of: #"^\[\d+\] "#, with: "", options: .regularExpression),
             AgentState(rawValue: item.agent_status) ?? .unknown)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Menu bar image: the AeroSpace workspace numbers, filled with their agents' state.
    static func image(_ badges: [AgentBadge]) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let widths = badges.map { max(16, ($0.number as NSString).size(withAttributes: attributes).width + 8) }
        let size = NSSize(width: widths.reduce(0, +) + CGFloat(max(badges.count - 1, 0)) * 3, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            var x: CGFloat = 0
            for (badge, width) in zip(badges, widths) {
                badge.state.color.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: width, height: 16), xRadius: 4, yRadius: 4).fill()
                let text = badge.number as NSString
                let t = text.size(withAttributes: attributes)
                text.draw(at: NSPoint(x: x + (width - t.width) / 2, y: (16 - t.height) / 2), withAttributes: attributes)
                x += width + 3
            }
            return true
        }
        image.isTemplate = false   // keep the colours
        return image
    }
}

extension AppModel {
    func watchAgents() {
        Task { @MainActor [weak self] in
            while true {
                guard let self else { return }
                await self.updateAgentBadges()
                try? await Task.sleep(nanoseconds: AgentStatus.interval)
            }
        }
    }

    private func updateAgentBadges() async {
        let linked = store.workspaces.filter { !$0.herdr.trimmed.isEmpty && !opened.numbers(of: $0.id).isEmpty }
        var badges: [AgentBadge] = []
        if Prefs.agentStatus && Prefs.showMenuBar && !linked.isEmpty {
            let (code, out) = await Shell.aerospace(["list-windows", "--all", "--format", "%{workspace}"])
            let occupied = code == 0 ? Set(out.split(separator: "\n").map { String($0).trimmed }) : []
            var states: [String: [String: AgentState]] = [:]
            for machine in Set(linked.map { $0.herdrMachine.trimmed }) {
                states[machine] = await AgentStatus.fetch(machine: machine) ?? [:]
            }
            for ws in linked {
                let state = states[ws.herdrMachine.trimmed]?[ws.herdr.trimmed] ?? .unknown
                for number in opened.numbers(of: ws.id) where occupied.contains(number) {
                    badges.append(AgentBadge(number: number, name: ws.name, state: state))
                }
            }
        }
        badges.sort { $0.number.localizedStandardCompare($1.number) == .orderedAscending }
        if badges != agentBadges { agentBadges = badges }
    }
}
