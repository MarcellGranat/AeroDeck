import AppKit
import SwiftUI

/// Optional: outlines the focused window with a click-through panel. Needs no permission,
/// since the window list gives positions to every app. It polls, so the outline can trail
/// a window being dragged.
@MainActor
final class FocusBorder {
    static let idleInterval: TimeInterval = 0.1
    static let movingInterval: TimeInterval = 1.0 / 60
    static let settleTime: TimeInterval = 0.5
    static let cornerRadius: CGFloat = 12
    /// Smaller windows (tooltips, popovers, the slivers of hidden AeroSpace workspaces) are skipped.
    static let minimumSize = CGSize(width: 120, height: 80)

    private var task: Task<Void, Never>?
    private var panel: NSPanel?
    private let view = BorderView()
    private var lastChange = Date.distantPast

    /// Start, restyle or stop according to the preferences.
    func apply() {
        guard Prefs.focusBorder else { return stop() }
        view.color = NSColor(hex: Prefs.focusBorderColor) ?? .controlAccentColor
        view.width = CGFloat(Prefs.focusBorderWidth)
        view.needsDisplay = true
        lastChange = Date()
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.update()
                let moving = Date().timeIntervalSince(self.lastChange) < Self.settleTime
                let interval = moving ? Self.movingInterval : Self.idleInterval
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    private func stop() {
        task?.cancel()
        task = nil
        panel?.orderOut(nil)
    }

    private func update() {
        guard let window = Self.focusedWindowFrame() else {
            panel?.orderOut(nil)
            return
        }
        let p = panel ?? makePanel()
        let frame = window.insetBy(dx: -view.width, dy: -view.width)
        if p.frame != frame {
            p.setFrame(frame, display: true)
            lastChange = Date()
        }
        if !p.isVisible { p.orderFrontRegardless() }
    }

    /// The frontmost app's top normal window, in AppKit screen coordinates. Nil when there
    /// is nothing to outline: AeroDeck itself, no window on screen, or native full screen.
    private static func focusedWindowFrame() -> CGRect? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]]
        else { return nil }

        for info in list {   // front to back
            guard info[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width >= minimumSize.width, rect.height >= minimumSize.height
            else { continue }
            // The window list counts from the top of the primary screen, AppKit from its bottom.
            let frame = CGRect(x: rect.minX, y: primary.frame.height - rect.maxY,
                               width: rect.width, height: rect.height)
            let onScreen = NSScreen.screens.contains { screen in
                let shown = screen.frame.intersection(frame)
                return shown.width >= minimumSize.width && shown.height >= minimumSize.height
            }
            guard onScreen else { continue }
            return NSScreen.screens.contains { $0.frame == frame } ? nil : frame
        }
        return nil
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.contentView = view
        panel = p
        return p
    }
}

private final class BorderView: NSView {
    var color: NSColor = .controlAccentColor
    var width: CGFloat = 0

    override func draw(_ dirtyRect: NSRect) {
        // The stroke sits just outside the window, its inner edge following the corners.
        let radius = FocusBorder.cornerRadius + width / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2),
                                xRadius: radius, yRadius: radius)
        path.lineWidth = width
        color.setStroke()
        path.stroke()
    }
}

extension NSColor {
    /// "#rrggbb"
    convenience init?(hex: String) {
        let digits = hex.trimmed.drop { $0 == "#" }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
                  green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255,
                  alpha: 1)
    }

    var hex: String? {
        guard let c = usingColorSpace(.sRGB) else { return nil }
        let channel = { (v: CGFloat) in Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x",
                      channel(c.redComponent), channel(c.greenComponent), channel(c.blueComponent))
    }
}
