// Background for the 660 pt Finder window in package_dmg.sh.
import AppKit

let bounds = NSRect(x: 0, y: 0, width: 660, height: 420)
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 660, pixelsHigh: 420,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
func ink(_ hex: Int, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func label(_ value: String, _ y: CGFloat, _ font: NSFont, _ color: NSColor) {
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    let width = (value as NSString).size(withAttributes: attributes).width
    (value as NSString).draw(at: NSPoint(x: (660 - width) / 2, y: y), withAttributes: attributes)
}

NSGradient(colors: [ink(0xe7eeff), ink(0xf7f8fc), ink(0xddf5f2)])!.draw(in: bounds, angle: -22)
for x: CGFloat in [170, 490] {
    ink(0xffffff, alpha: 0.6).setFill()
    NSBezierPath(roundedRect: NSRect(x: x - 84, y: 124, width: 168, height: 168),
                 xRadius: 32, yRadius: 32).fill()
}
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 297, y: 219))
arrow.line(to: NSPoint(x: 363, y: 219))
arrow.move(to: NSPoint(x: 349, y: 233))
arrow.line(to: NSPoint(x: 363, y: 219))
arrow.line(to: NSPoint(x: 349, y: 205))
arrow.lineWidth = 3.5
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
ink(0x3461b5).setStroke()
arrow.stroke()

label("ResolveKeyFix", 330, .systemFont(ofSize: 32, weight: .bold), ink(0x1c2843))
label("Drag ResolveKeyFix to Applications", 68, .systemFont(ofSize: 17, weight: .semibold), ink(0x192a43))
label("Open it from Applications and allow Accessibility access.", 42, .systemFont(ofSize: 13), ink(0x4e6278))
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
