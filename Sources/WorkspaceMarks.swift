import AppKit

/// Herdr's state of a workspace's agents.
enum AgentState: String {
    case blocked, working, done, idle, unknown

    var color: NSColor {
        switch self {
        case .blocked: return .systemRed
        case .working: return .systemYellow
        case .done: return .systemCyan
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
    var icon: String? = nil          // SF symbol of the AeroDeck workspace open there

    /// The menu bar image: number and workspace icon in a flat box. Herdr-linked ones are
    /// filled with their agents' state, the focused one is outlined.
    static func image(_ marks: [WorkspaceMark]) -> NSImage {
        let height: CGFloat = 17, gap: CGFloat = 4, padding: CGFloat = 5, spacing: CGFloat = 3, iconHeight: CGFloat = 11
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)

        func symbol(_ mark: WorkspaceMark) -> (image: NSImage, size: NSSize)? {
            let color = mark.state == nil ? NSColor.labelColor : NSColor.black
            let style = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                .applying(.init(paletteColors: [color]))
            guard let name = mark.icon, let image = NSImage(systemSymbolName: name, accessibilityDescription: mark.name)?
                .withSymbolConfiguration(style), image.size.height > 0 else { return nil }
            return (image, NSSize(width: image.size.width * iconHeight / image.size.height, height: iconHeight))
        }

        let widths = marks.map { mark -> CGFloat in
            let text = (mark.number as NSString).size(withAttributes: [.font: font]).width
            return max(18, text + (symbol(mark).map { spacing + $0.size.width } ?? 0) + padding * 2)
        }
        let size = NSSize(width: widths.reduce(0, +) + CGFloat(max(marks.count - 1, 0)) * gap, height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            var x: CGFloat = 0
            for (mark, width) in zip(marks, widths) {
                let box = NSRect(x: x, y: 0, width: width, height: height).insetBy(dx: 0.75, dy: 0.75)
                let shape = NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5)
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
                let icon = symbol(mark)
                let content = t.width + (icon.map { spacing + $0.size.width } ?? 0)
                let start = x + (width - content) / 2
                text.draw(at: NSPoint(x: start, y: (height - t.height) / 2), withAttributes: attributes)
                if let icon {
                    icon.image.draw(in: NSRect(origin: NSPoint(x: start + t.width + spacing, y: (height - icon.size.height) / 2),
                                               size: icon.size))
                }
                x += width + gap
            }
            return true
        }
        image.isTemplate = false   // keep the colours
        return image
    }
}
