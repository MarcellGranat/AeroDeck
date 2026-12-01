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

/// One AeroSpace workspace in the menu bar.
struct WorkspaceMark: Equatable {
    let number: String
    let focused: Bool
    var name: String? = nil          // the herdr-linked workspace open there
    var state: AgentState? = nil     // nil = not linked: plain number

    /// The menu bar image: linked workspaces filled with their agents' state, the focused one outlined.
    static func image(_ marks: [WorkspaceMark]) -> NSImage {
        let height: CGFloat = 18, gap: CGFloat = 3
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let widths = marks.map { max(18, ($0.number as NSString).size(withAttributes: [.font: font]).width + 8) }
        let size = NSSize(width: widths.reduce(0, +) + CGFloat(max(marks.count - 1, 0)) * gap, height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            var x: CGFloat = 0
            for (mark, width) in zip(marks, widths) {
                let box = NSRect(x: x, y: 0, width: width, height: height).insetBy(dx: 0.75, dy: 0.75)
                let shape = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
                if let state = mark.state {
                    state.color.setFill()
                    shape.fill()
                }
                if mark.focused {
                    NSColor.labelColor.setStroke()
                    shape.lineWidth = 1.5
                    shape.stroke()
                }
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font, .foregroundColor: mark.state == nil ? NSColor.labelColor : NSColor.black]
                let text = mark.number as NSString
                let t = text.size(withAttributes: attributes)
                text.draw(at: NSPoint(x: x + (width - t.width) / 2, y: (height - t.height) / 2), withAttributes: attributes)
                x += width + gap
            }
            return true
        }
        image.isTemplate = false   // keep the colours
        return image
    }
}
