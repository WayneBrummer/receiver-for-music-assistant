// Renders Resources/AppIcon.icns: the knob mark on a graphite tile with a glowing amber LED ring.
// Usage: swift scripts/make-icon.swift <output-dir>
import AppKit

let graphiteTop = NSColor(red: 0x34 / 255, green: 0x31 / 255, blue: 0x2C / 255, alpha: 1)
let graphiteBottom = NSColor(red: 0x1E / 255, green: 0x1C / 255, blue: 0x19 / 255, alpha: 1)
let phosphor = NSColor(red: 1, green: 0xB5 / 255, blue: 0x47 / 255, alpha: 1)
let phosphorDim = NSColor(red: 0x6E / 255, green: 0x53 / 255, blue: 0x30 / 255, alpha: 1)
let ivory = NSColor(red: 0xDC / 255, green: 0xD5 / 255, blue: 0xC8 / 255, alpha: 1)

let sweep: CGFloat = 270, ledCount = 11, pointer: CGFloat = 0.62
func point(_ c: CGPoint, _ r: CGFloat, _ f: CGFloat) -> CGPoint {
    let a = (-sweep / 2 + sweep * f) * .pi / 180
    return CGPoint(x: c.x + r * sin(a), y: c.y + r * cos(a))
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824/1024 tile with ~22% corner radius.
    let inset = s * 100 / 1024
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03,
                  color: NSColor.black.withAlphaComponent(0.45).cgColor)
    NSGradient(starting: graphiteTop, ending: graphiteBottom)!.draw(in: tilePath, angle: -90)
    ctx.restoreGState()
    NSColor.white.withAlphaComponent(0.06).setStroke()
    tilePath.lineWidth = max(1, s * 0.004)
    tilePath.stroke()

    let c = CGPoint(x: tile.midX, y: tile.midY - tile.height * 0.01)
    let ringR = tile.width * 0.34, knobR = tile.width * 0.24

    // LED ring (lit up to the pointer, with glow)
    for i in 0..<ledCount {
        let f = CGFloat(i) / CGFloat(ledCount - 1)
        let lit = f <= pointer + 0.01
        let p = point(c, ringR, f)
        let d = tile.width * (lit ? 0.045 : 0.038)
        ctx.saveGState()
        if lit { ctx.setShadow(offset: .zero, blur: tile.width * 0.04, color: phosphor.withAlphaComponent(0.9).cgColor) }
        (lit ? phosphor : phosphorDim.withAlphaComponent(0.6)).setFill()
        NSBezierPath(ovalIn: NSRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)).fill()
        ctx.restoreGState()
    }

    // Knob body
    let knobRect = NSRect(x: c.x - knobR, y: c.y - knobR, width: knobR * 2, height: knobR * 2)
    let knob = NSBezierPath(ovalIn: knobRect)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -tile.width * 0.02), blur: tile.width * 0.05,
                  color: NSColor.black.withAlphaComponent(0.6).cgColor)
    NSGradient(colors: [NSColor(red: 0x46 / 255, green: 0x42 / 255, blue: 0x3C / 255, alpha: 1),
                        NSColor(red: 0x22 / 255, green: 0x20 / 255, blue: 0x1D / 255, alpha: 1)])!
        .draw(in: knob, relativeCenterPosition: NSPoint(x: -0.3, y: 0.4))
    ctx.restoreGState()
    NSColor.white.withAlphaComponent(0.09).setStroke()
    knob.lineWidth = max(1, tile.width * 0.008)
    knob.stroke()

    // Pointer
    let ptr = NSBezierPath()
    ptr.move(to: point(c, knobR * 0.35, pointer))
    ptr.line(to: point(c, knobR * 0.8, pointer))
    ptr.lineWidth = tile.width * 0.035
    ptr.lineCapStyle = .round
    ivory.setStroke()
    ptr.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources")
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: iconset.appending(path: "icon_\(base)x\(base).png"))
    try render(base * 2).write(to: iconset.appending(path: "icon_\(base)x\(base)@2x.png"))
}
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.appending(path: "AppIcon.icns").path]
try p.run()
p.waitUntilExit()
try render(1024).write(to: out.appending(path: "AppIcon-preview.png"))
print("Wrote \(out.path)/AppIcon.icns")
