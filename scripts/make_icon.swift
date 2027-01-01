import Cocoa

let iconsetPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/AppIcon.iconset"
let fm = FileManager.default
try fm.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

let specs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS squircle inset
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    // Deep slate gradient background
    let colors = [
        CGColor(red: 0.11, green: 0.13, blue: 0.19, alpha: 1.0),
        CGColor(red: 0.06, green: 0.07, blue: 0.11, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: s / 2, y: s), end: CGPoint(x: s / 2, y: 0), options: [])

    // Subtle DaVinci-inspired RGB color wheel glow rings in top-right
    let glowColors: [(CGFloat, CGFloat, CGFloat, CGPoint)] = [
        (0.95, 0.28, 0.32, CGPoint(x: s * 0.32, y: s * 0.72)),
        (0.22, 0.82, 0.45, CGPoint(x: s * 0.68, y: s * 0.72)),
        (0.25, 0.56, 0.98, CGPoint(x: s * 0.50, y: s * 0.36))
    ]
    for (r, g, b, pt) in glowColors {
        let gCols = [
            CGColor(red: r, green: g, blue: b, alpha: 0.28),
            CGColor(red: r, green: g, blue: b, alpha: 0.0)
        ] as CFArray
        let rGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gCols, locations: [0, 1])!
        ctx.drawRadialGradient(rGrad, startCenter: pt, startRadius: 0, endCenter: pt, endRadius: s * 0.42, options: [])
    }

    // Keycap body
    let capW = s * 0.62
    let capH = s * 0.54
    let capRect = CGRect(x: (s - capW) / 2, y: (s - capH) / 2 + s * 0.01, width: capW, height: capH)
    let capPath = CGPath(roundedRect: capRect, cornerWidth: s * 0.11, cornerHeight: s * 0.11, transform: nil)
    ctx.setFillColor(CGColor(red: 0.16, green: 0.19, blue: 0.26, alpha: 0.92))
    ctx.addPath(capPath)
    ctx.fillPath()
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1.0, s * 0.016))
    ctx.addPath(capPath)
    ctx.strokePath()

    // Center the Command glyph.
    let cmdStr = "⌘" as NSString
    let cmdFont = NSFont.systemFont(ofSize: s * 0.30, weight: .semibold)
    let cmdAttrs: [NSAttributedString.Key: Any] = [
        .font: cmdFont,
        .foregroundColor: NSColor.white
    ]
    let cmdSize = cmdStr.size(withAttributes: cmdAttrs)
    cmdStr.draw(
        at: CGPoint(x: (s - cmdSize.width) / 2, y: (s - cmdSize.height) / 2 + s * 0.01),
        withAttributes: cmdAttrs
    )

    // Subtle outer border
    ctx.restoreGState()
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.15))
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.addPath(path)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (size, filename) in specs {
    let data = renderIcon(size: size)
    let url = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
    try data.write(to: url)
}
print("Generated iconset at \(iconsetPath)")
