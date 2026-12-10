// Build-time helper: draws the Photo Triage icon into an .iconset folder.
// Usage: make-icon <output.iconset>
import AppKit

func drawIcon(pixels: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let s = CGFloat(pixels)
    let cg = ctx.cgContext
    cg.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // Rounded-square plate with the standard icon margin.
    let plate = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    let platePath = NSBezierPath(roundedRect: plate, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(colors: [NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.30, alpha: 1),
                        NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.13, alpha: 1)])?
        .draw(in: platePath, angle: -90)

    // Photo card.
    let card = NSRect(x: s * 0.22, y: s * 0.30, width: s * 0.56, height: s * 0.42)
    let cardPath = NSBezierPath(roundedRect: card, xRadius: s * 0.035, yRadius: s * 0.035)
    NSColor.white.setFill()
    cardPath.fill()
    let inner = card.insetBy(dx: s * 0.028, dy: s * 0.028)
    let innerPath = NSBezierPath(roundedRect: inner, xRadius: s * 0.015, yRadius: s * 0.015)
    NSGraphicsContext.saveGraphicsState()
    innerPath.addClip()
    NSGradient(colors: [NSColor(calibratedRed: 0.98, green: 0.72, blue: 0.38, alpha: 1),
                        NSColor(calibratedRed: 0.36, green: 0.62, blue: 0.90, alpha: 1)])?
        .draw(in: inner, angle: 90)
    NSColor(calibratedRed: 1.0, green: 0.95, blue: 0.75, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: inner.minX + inner.width * 0.62, y: inner.minY + inner.height * 0.52,
                                width: inner.height * 0.26, height: inner.height * 0.26)).fill()
    let hills = NSBezierPath()
    hills.move(to: NSPoint(x: inner.minX, y: inner.minY))
    hills.line(to: NSPoint(x: inner.minX, y: inner.minY + inner.height * 0.22))
    hills.line(to: NSPoint(x: inner.minX + inner.width * 0.30, y: inner.minY + inner.height * 0.62))
    hills.line(to: NSPoint(x: inner.minX + inner.width * 0.52, y: inner.minY + inner.height * 0.30))
    hills.line(to: NSPoint(x: inner.minX + inner.width * 0.70, y: inner.minY + inner.height * 0.48))
    hills.line(to: NSPoint(x: inner.maxX, y: inner.minY + inner.height * 0.16))
    hills.line(to: NSPoint(x: inner.maxX, y: inner.minY))
    hills.close()
    NSColor(calibratedRed: 0.13, green: 0.27, blue: 0.33, alpha: 1).setFill()
    hills.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Keep badge (green check) and bin badge (red cross).
    func badge(center: NSPoint, color: NSColor, draw: (NSRect) -> Void) {
        let r = s * 0.105
        let rect = NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.13, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: -s * 0.018, dy: -s * 0.018)).fill()
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor.white.setStroke()
        draw(rect)
    }
    badge(center: NSPoint(x: s * 0.70, y: s * 0.30), color: NSColor(calibratedRed: 0.18, green: 0.68, blue: 0.38, alpha: 1)) { rect in
        let p = NSBezierPath()
        p.lineWidth = s * 0.03
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.move(to: NSPoint(x: rect.minX + rect.width * 0.27, y: rect.midY))
        p.line(to: NSPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.32))
        p.line(to: NSPoint(x: rect.minX + rect.width * 0.74, y: rect.minY + rect.height * 0.68))
        p.stroke()
    }
    badge(center: NSPoint(x: s * 0.30, y: s * 0.30), color: NSColor(calibratedRed: 0.82, green: 0.27, blue: 0.24, alpha: 1)) { rect in
        let p = NSBezierPath()
        p.lineWidth = s * 0.03
        p.lineCapStyle = .round
        let a = rect.insetBy(dx: rect.width * 0.31, dy: rect.height * 0.31)
        p.move(to: NSPoint(x: a.minX, y: a.minY)); p.line(to: NSPoint(x: a.maxX, y: a.maxY))
        p.move(to: NSPoint(x: a.minX, y: a.maxY)); p.line(to: NSPoint(x: a.maxX, y: a.minY))
        p.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-icon <output.iconset>\n".data(using: .utf8)!)
    exit(2)
}
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]
for v in variants {
    guard let data = drawIcon(pixels: v.pixels) else {
        FileHandle.standardError.write("could not draw \(v.name)\n".data(using: .utf8)!)
        exit(1)
    }
    try data.write(to: URL(fileURLWithPath: out).appendingPathComponent(v.name + ".png"))
}
print("wrote \(variants.count) icon images to \(out)")
