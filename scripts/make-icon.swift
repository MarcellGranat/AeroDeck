#!/usr/bin/env swift
// Draws the app icon into Resources/AppIcon.iconset. Run from the repo root:
//   swift scripts/make-icon.swift
import AppKit

let outDir = "Resources/AppIcon.iconset"

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func rounded(_ r: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
}

/// Everything is laid out on a 1024-point canvas.
func draw() {
    let tile = rounded(NSRect(x: 100, y: 100, width: 824, height: 824), 186)
    NSGradient(starting: color(0x2B1D63), ending: color(0x0E8C92))!.draw(in: tile, angle: -60)

    // A deck of three cards, back to front.
    let cards: [(NSRect, CGFloat)] = [
        (NSRect(x: 302, y: 646, width: 420, height: 130), 0.28),
        (NSRect(x: 262, y: 576, width: 500, height: 150), 0.55),
    ]
    for (rect, alpha) in cards {
        color(0xFFFFFF, alpha).setFill()
        rounded(rect, 46).fill()
    }

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, 0.35)
    shadow.shadowBlurRadius = 40
    shadow.shadowOffset = NSSize(width: 0, height: -18)
    shadow.set()
    color(0xFFFFFF).setFill()
    rounded(NSRect(x: 212, y: 232, width: 600, height: 420), 62).fill()
    NSGraphicsContext.restoreGraphicsState()

    // The front card is a tiled workspace: one tall window, two stacked.
    color(0x2B1D63).setFill()
    rounded(NSRect(x: 256, y: 276, width: 292, height: 332), 34).fill()
    color(0x0E8C92).setFill()
    rounded(NSRect(x: 576, y: 456, width: 192, height: 152), 30).fill()
    color(0xFFB547).setFill()
    rounded(NSRect(x: 576, y: 276, width: 192, height: 152), 30).fill()

    // Launch triangle.
    let play = NSBezierPath()
    play.move(to: NSPoint(x: 352, y: 528))
    play.line(to: NSPoint(x: 352, y: 356))
    play.line(to: NSPoint(x: 488, y: 442))
    play.close()
    play.lineWidth = 30
    play.lineJoinStyle = .round
    color(0xFFB547).set()
    play.fill()
    play.stroke()
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let t = NSAffineTransform()
        t.scale(by: CGFloat(px) / 1024)
        t.concat()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
print("wrote \(outDir)")
