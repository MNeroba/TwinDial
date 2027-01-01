import AppKit

// Finder background. Icon centres are set in DiskImage.py.
let image = NSImage(size: NSSize(width: 560, height: 320))
image.lockFocus()
let rect = NSRect(origin: .zero, size: image.size)
NSGradient(starting: NSColor(srgbRed: 0.90, green: 0.89, blue: 1, alpha: 1),
           ending: NSColor(srgbRed: 0.83, green: 0.97, blue: 0.97, alpha: 1))!.draw(in: rect, angle: -25)
let ink = NSColor(srgbRed: 0.19, green: 0.19, blue: 0.36, alpha: 1)
func line(_ text: String, _ y: CGFloat, _ font: NSFont) {
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
    let width = (text as NSString).size(withAttributes: attributes).width
    (text as NSString).draw(at: NSPoint(x: (560-width)/2, y: y), withAttributes: attributes)
}
line("TwinDial", 252, .systemFont(ofSize: 28, weight: .bold))
line("Drag TwinDial to Applications", 28, .systemFont(ofSize: 15, weight: .medium))
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 242, y: 170))
arrow.line(to: NSPoint(x: 318, y: 170))
arrow.move(to: NSPoint(x: 300, y: 188))
arrow.line(to: NSPoint(x: 318, y: 170))
arrow.line(to: NSPoint(x: 300, y: 152))
arrow.lineWidth = 6
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
NSColor(srgbRed: 0.36, green: 0.32, blue: 0.72, alpha: 1).setStroke()
arrow.stroke()
image.unlockFocus()
try image.tiffRepresentation!.write(to: URL(fileURLWithPath: ".build/Install.tiff"))
