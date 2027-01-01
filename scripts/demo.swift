// Draw a schematic edit session using synthetic footage. Run with scripts/demo.sh.
import AppKit

let width = 960, height = 432, fps = 15
let demoTitle = "Alpenglühen"
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let white = 0xf6f8ff, muted = 0xabb7cb, mint = 0x78edc1, blue = 0x8abaff
func color(_ hex: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: alpha)
}

func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ hex: Int, _ alpha: Double = 1) {
    color(hex, alpha).setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
}

@discardableResult
func text(_ str: String, _ x: Double, _ y: Double, _ size: Double, _ hex: Int,
          _ weight: NSFont.Weight = .medium, centered: Bool = false, mono: Bool = false) -> Double {
    let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
                    : NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color(hex)]
    let extent = (str as NSString).size(withAttributes: attrs)
    let origin = NSPoint(x: x - (centered ? extent.width / 2 : 0), y: y - extent.height / 2)
    (str as NSString).draw(at: origin, withAttributes: attrs)
    return extent.width
}

func mountain(_ peaks: [(Double,Double)], _ hex: Int, _ seed: Double) {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 0, y: 120))
    for (a,b) in zip(peaks, peaks.dropFirst()) {
        for x in stride(from: a.0, to: b.0, by: 1) {
            let jitter = sin(0.39*x+seed) * 2.3 + sin(x*1.14) * 0.9 + cos(0.165*x) * 2.4
            path.line(to: NSPoint(x: x, y: a.1 + (b.1-a.1)*(x-a.0)/(b.0-a.0) + jitter))
        }
    }
    path.line(to: NSPoint(x: 480, y: 120))
    path.close()
    color(hex).setFill()
    path.fill()
}

func landscape() {
    NSGraphicsContext.saveGraphicsState()
    let shift = NSAffineTransform()
    shift.translateX(by: 26, yBy: 71)
    shift.concat()
    let rect = NSRect(x: 0, y: 0, width: 478, height: 184)
    NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).addClip()
    NSGradient(colors: [color(0x7763aa), color(0xff9273), color(0xffcf8a)])!.draw(in: rect, angle: 90)
    box(362, 27, 62, 62, 31, 0xffe6b2)
    mountain([(0,55),(55,68),(100,30),(129,59),(147,49),(179,73),(232,24),(264,55),(281,47),(315,66),(343,43),(391,80),(456,38),(480,59)],0xd06c6e,1)
    mountain([(0,57),(48,86),(104,40),(165,84),(190,70),(232,37),(303,90),(332,67),(387,99),(457,51),(480,78)],0x834666,2)
    mountain([(0,53),(51,82),(86,64),(138,92),(211,117),(307,116),(374,94),(417,76),(480,45)],0x352e56,3)
    NSGradient(colors: [color(0xe28878),color(0x714b72),color(0x232949)])!
        .draw(in: NSRect(x: 0, y: 119, width: 478, height: 66), angle: 90)
    for i in 0..<38 {
        let v = Double(i)
        box(392 + sin(v*7)*17 - (40-v)/2, 119+v*1.6, (40-v)*(1+0.38*cos(v*2)), 1, 0, 0xffdfb1, 0.55-v/80)
    }
    for i in 0..<220 {
        let v = Double(i)
        box(240+240*sin(v*1.3), 151+31*sin(v*0.71), 12+10*sin(v), 1, 0, 0xffe6cb, 0.19)
    }
    NSGraphicsContext.restoreGraphicsState()
}

func ease(_ t: Double, _ from: Double, _ to: Double) -> Double {
    let u = max(0, min(1, (t-from)/(to-from)))
    return u*u*(3-2*u)
}

func pointer(_ x: Double, _ y: Double, pulse: Double) {
    if pulse > 0 && pulse < 1 {
        let r = 9+20*pulse
        let circle = NSBezierPath(ovalIn: NSRect(x: x-r, y: y-r, width: 2*r, height: 2*r))
        color(white, 1-pulse).setStroke()
        circle.lineWidth = 3
        circle.stroke()
    }
    let p = NSBezierPath()
    p.move(to: NSPoint(x: x,y: y))
    for (dx,dy) in [(0,25),(6,19),(11,29),(16,26),(11,17),(21,17)] {
        p.line(to: NSPoint(x: x+Double(dx), y: y+Double(dy)))
    }
    p.close()
    color(0x11151e).setFill()
    color(white).setStroke()
    p.lineWidth = 1.8
    p.lineJoinStyle = .round
    p.fill()
    p.stroke()
}

func draw(_ t: Double) {
    let typing = t >= 2.4 && t < 5.4
    let play = t < 1.6
    let blade = t >= 5.86
    let progress = max(0, min(1, (t - 2.55) / 1.65))
    let title = String(demoTitle.prefix(Int(progress * Double(demoTitle.count))))
    let tint = typing ? mint : blue
    box(0,0,960,432,0,0x10151f)
    for (i,c) in [0xf57873,0xf7c66d,0x62cb95].enumerated() {
        box(28+Double(i)*20,23,12,12,6,c)
    }
    text(typing ? "Typing a title" : "Timeline shortcuts",104,29,20,white,.semibold)
    box(820,11,113,37,11,tint)
    text(typing ? "T   DE" : "⌘  EN",876,29,21,0x0f1b30,.bold,centered:true)
    box(26,57,908,1,0,0x303849)
    landscape()
    if !title.isEmpty {
        text(title,265,165,44,0x453454,.bold,centered:true)
        text(title,265,163,44,white,.bold,centered:true)
    }

    text("Title",533,88,18,muted,.semibold)
    box(532,108,402,57,9,typing ? mint : 0x404a5b)
    box(534,110,398,53,7,0x191f2c)
    let w = text(title,549,136,23,white)
    if typing && (progress < 1 || Int(t*3) % 2 == 0) { box(551+w,122,2,28,1,mint) }
    if !typing && title.isEmpty { text("Enter text",549,136,21,0x8a96aa) }
    for (i,key) in ["J","K","L","B"].enumerated() {
        let on = (key == "L" && play) || (key == "B" && blade)
        let x = 533+Double(i)*52+(i == 3 ? 17 : 0)
        box(x,197,43,46,9,on ? 0x4e80c7 : 0x424e61)
        box(x,197,43,42,9,on ? blue : 0x293345)
        text(key,x+21.5,218,21,on ? 0x12223c : muted,.semibold,centered:true)
    }
    if play || blade { text(play ? "Play forward" : "Blade mode",772,218,19,blue,.semibold) }
    if typing { text("Text input",772,218,19,mint,.semibold) }
    box(26,273,908,1,0,0x303849)
    for i in 0...68 {
        box(80+Double(i)*12.5,284,1,i % 4 == 0 ? 11 : 5,0,0x66748c)
    }
    for (i,label) in ["V2","V1","A1"].enumerated() {
        text(label,31,316+Double(i)*38,15,muted,.medium,mono:true)
    }
    box(80,302,854,29,5,0x202734)
    box(202,302,526,29,5,0x685795)
    text("T",216,316,16,white,.bold)
    text(title,245,316,15,white)
    for (x,w,shade) in [(80.0,119.0,0x36658e),(202,526,0x397bb0),(731,203,0x38689b)] {
        box(x,335,w,38,5,shade)
        box(x+3,338,w-6,3,1,0xbce4ff,0.42)
    }
    box(80,377,854,31,5,0x246956)
    for i in 0..<281 {
        let v = Double(i)
        let h = 2+abs(sin(v*2.7)*cos(v/12)+0.4*sin(v*0.74))*17
        box(85+v*3,392-h/2,1.8,h,0.8,mint,0.78)
    }
    if t >= 6.53 { box(611,335,4,38,0,0x10151f) }
    let head = 262 + 208*min(1,t/1.6)
    box(head-1,286,2,127,0,0xff796d)
    box(head-6,282,12,10,3,0xff796d)
    let blend = ease(t,1.7,2.38)-ease(t,4.87,5.4)
    let x = 613+175*blend+44*ease(t,6.54,6.95)
    let y = 353-218*blend
    if blade {
        box(x-1,335,2,38,0,white)
        text("✂",x+8,y,24,white,.bold)
    } else {
        pointer(x,y,pulse:max(0,t-(t < 5 ? 2.4 : 5.4))*3.4)
    }
}

for i in 0..<(8*fps) {
    try autoreleasepool {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
        context.cgContext.translateBy(x: 0,y: CGFloat(height))
        context.cgContext.scaleBy(x: 1,y: -1)
        draw(Double(i)/Double(fps))
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to:
            output.appendingPathComponent(String(format: "%03d.png",i)))
    }
}
