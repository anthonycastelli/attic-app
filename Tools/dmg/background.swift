// Draws the Mac disk image's window background: Attic's cream ground, an arrow from the app
// to Applications, and a line saying what to do. make-dmg.sh runs it at 1x and 2x.
//
//   swift Tools/dmg/background.swift <out.png> <scale>
//
// The layout (window size and where the two icons sit) must match make-dmg.sh.

import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let scale = Double(arguments[2]) else {
    FileHandle.standardError.write(Data("usage: background.swift <out.png> <scale>\n".utf8))
    exit(64)
}

let size = CGSize(width: 640, height: 400)
let appCenter = CGPoint(x: 160, y: 185)
let applicationsCenter = CGPoint(x: 480, y: 185)

// The brand colors from Assets.xcassets (light appearance).
let ground = NSColor(srgbRed: 1.000, green: 0.965, blue: 0.902, alpha: 1)       // BrandBackground
let groundLow = NSColor(srgbRed: 0.980, green: 0.930, blue: 0.850, alpha: 1)
let accent = NSColor(srgbRed: 0.184, green: 0.247, blue: 0.561, alpha: 1)       // AccentColor
let highlight = NSColor(srgbRed: 1.000, green: 0.761, blue: 0.353, alpha: 1)    // BrandHighlight
let secondary = NSColor(srgbRed: 0.361, green: 0.357, blue: 0.396, alpha: 1)    // BrandTextSecondary

let pixels = NSSize(width: size.width * scale, height: size.height * scale)
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0,
) else { exit(1) }
rep.size = NSSize(width: size.width, height: size.height)

NSGraphicsContext.saveGraphicsState()
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = context
let cg = context.cgContext
// Draw top-down, like Finder's icon positions.
cg.translateBy(x: 0, y: size.height)
cg.scaleBy(x: 1, y: -1)

// The ground: cream, a little warmer toward the bottom.
NSGradient(starting: ground, ending: groundLow)!
    .draw(in: NSRect(origin: .zero, size: size), angle: 90)

// A soft amber glow behind each icon, so they sit on something.
for center in [appCenter, applicationsCenter] {
    let glow = NSGradient(colors: [highlight.withAlphaComponent(0.28), highlight.withAlphaComponent(0)])!
    glow.draw(fromCenter: center, radius: 0, toCenter: center, radius: 96, options: [])
}

// The arrow: a gentle arc between the icons, ending in a rounded head.
let start = CGPoint(x: appCenter.x + 92, y: appCenter.y - 6)
let end = CGPoint(x: applicationsCenter.x - 92, y: applicationsCenter.y - 6)
let control = CGPoint(x: (start.x + end.x) / 2, y: appCenter.y - 30)
let arc = NSBezierPath()
arc.move(to: start)
// The dots stop short of the head.
let dotsEnd = CGPoint(x: end.x - 22 * cos(atan2(end.y - control.y, end.x - control.x)),
                      y: end.y - 22 * sin(atan2(end.y - control.y, end.x - control.x)))
arc.curve(to: dotsEnd, controlPoint1: control, controlPoint2: control)
arc.lineWidth = 5
arc.lineCapStyle = .round
arc.setLineDash([0.1, 13], count: 2, phase: 0)
accent.setStroke()
arc.stroke()

// The head: a filled, rounded triangle pointing along the curve's last stretch.
let angle = atan2(end.y - control.y, end.x - control.x)
let length: CGFloat = 20
let halfWidth: CGFloat = 10
let back = CGPoint(x: end.x - length * cos(angle), y: end.y - length * sin(angle))
let tip = CGPoint(x: end.x + 4 * cos(angle), y: end.y + 4 * sin(angle))
let head = NSBezierPath()
head.move(to: tip)
head.line(to: CGPoint(x: back.x + halfWidth * sin(angle), y: back.y - halfWidth * cos(angle)))
head.line(to: CGPoint(x: back.x - halfWidth * sin(angle), y: back.y + halfWidth * cos(angle)))
head.close()
head.lineJoinStyle = .round
head.lineWidth = 3
accent.setFill()
head.fill()
head.stroke()

// What to do, under the icons' names.
let paragraph = NSMutableParagraphStyle()
paragraph.alignment = .center
let caption = NSAttributedString(string: "Drag Attic to Applications to install it", attributes: [
    .font: NSFont.systemFont(ofSize: 14, weight: .medium),
    .foregroundColor: secondary,
    .paragraphStyle: paragraph,
])
// Text draws upright in a flipped context only when told it's flipped.
NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
caption.draw(in: NSRect(x: 0, y: 318, width: size.width, height: 24))

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
do {
    try png.write(to: URL(fileURLWithPath: arguments[1]))
} catch {
    FileHandle.standardError.write(Data("background.swift: \(error.localizedDescription)\n".utf8))
    exit(1)
}
