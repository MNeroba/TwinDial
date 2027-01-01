import AppKit

/// Template artwork follows the menu bar tint, including on light wallpapers.
@MainActor
enum StatusIcon {
    static let standard = artwork(active: false)
    static let active = artwork(active: true)

    private static func artwork(active: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 23, height: 18), flipped: false) { _ in
            let color: NSColor = active ? .systemOrange : .black
            color.setFill()
            color.setStroke()
            let speaker = NSBezierPath()
            speaker.move(to: NSPoint(x: 2, y: 6.5))
            speaker.line(to: NSPoint(x: 5, y: 6.5))
            speaker.line(to: NSPoint(x: 9.5, y: 3))
            speaker.line(to: NSPoint(x: 9.5, y: 15))
            speaker.line(to: NSPoint(x: 5, y: 11.5))
            speaker.line(to: NSPoint(x: 2, y: 11.5))
            speaker.close()
            speaker.lineWidth = 1.5
            speaker.lineJoinStyle = .round
            speaker.fill()
            speaker.stroke()
            let sun = NSBezierPath()
            let center = NSPoint(x: 12.5, y: 9)
            sun.appendArc(withCenter: center, radius: 4.2, startAngle: -90, endAngle: 90)
            sun.close()
            sun.fill()
            let rays = NSBezierPath()
            for i in -2...2 {
                let angle = CGFloat(i) * .pi / 4
                func point(_ r: CGFloat) -> NSPoint {
                    NSPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                }
                rays.move(to: point(6.3))
                rays.line(to: point(8.1))
            }
            rays.lineWidth = 1.5
            rays.lineCapStyle = .round
            rays.stroke()
            return true
        }
        image.isTemplate = !active
        image.accessibilityDescription = active ? "TwinDial · " + L("Keep Awake") : "TwinDial"
        return image
    }
}
