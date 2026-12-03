import AppKit

/// The app's mark: the volume knob from the popover — a ring of LED dots around a knob
/// with a pointer. Shared by the menu bar icon and the app icon generator.
enum Logo {
    /// LED positions sweep 270° like the on-screen knob.
    static let sweep: CGFloat = 270
    static let ledCount = 7
    /// Pointer position (fraction of the sweep) — a little past half, like a set volume.
    static let pointer: CGFloat = 0.62

    /// Angle in radians for a sweep fraction, measured clockwise from 12 o'clock.
    static func angle(_ fraction: CGFloat) -> CGFloat {
        (-sweep / 2 + sweep * fraction) * .pi / 180
    }

    static func point(center: CGPoint, radius: CGFloat, fraction: CGFloat) -> CGPoint {
        let a = angle(fraction)
        return CGPoint(x: center.x + radius * sin(a), y: center.y + radius * cos(a))
    }

    /// Menu bar template image (18 × 18 pt). While playing, the LEDs up to the pointer are lit.
    static func menuBarImage(playing: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let c = CGPoint(x: rect.midX, y: rect.midY - 0.25)
            NSColor.black.setStroke()
            NSColor.black.setFill()

            // Knob body
            let knob = NSBezierPath(ovalIn: NSRect(x: c.x - 4.6, y: c.y - 4.6, width: 9.2, height: 9.2))
            knob.lineWidth = 1.5
            knob.stroke()

            // Pointer
            let pointer = NSBezierPath()
            pointer.move(to: point(center: c, radius: 0.8, fraction: Logo.pointer))
            pointer.line(to: point(center: c, radius: 3.4, fraction: Logo.pointer))
            pointer.lineWidth = 1.6
            pointer.lineCapStyle = .round
            pointer.stroke()

            // LED ring
            for i in 0..<ledCount {
                let f = CGFloat(i) / CGFloat(ledCount - 1)
                let lit = playing && f <= Logo.pointer + 0.01
                let p = point(center: c, radius: 7.6, fraction: f)
                let d: CGFloat = lit ? 2.1 : 1.6
                NSColor.black.withAlphaComponent(lit ? 1 : 0.38).setFill()
                NSBezierPath(ovalIn: NSRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
