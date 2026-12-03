// Builds the README images from the theme renders.
//   RENDER_PREVIEWS=previews scripts/test.sh --filter ThemePreview
//   swift scripts/readme-images.swift previews docs/images
import AppKit

let args = CommandLine.arguments.dropFirst()
let input = URL(fileURLWithPath: args.first ?? "previews")
let output = URL(fileURLWithPath: args.dropFirst().first ?? "docs/images")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

/// Loads a PNG as a pixel-exact CGImage.
func load(_ name: String) -> CGImage {
    let src = CGImageSourceCreateWithURL(input.appending(path: "\(name).png") as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(src, 0, nil)!
}

/// Trims trailing rows that are just panel background, so each shot ends after its content.
func trimmed(_ image: CGImage) -> CGImage {
    let rep = NSBitmapImageRep(cgImage: image)
    let w = rep.pixelsWide, h = rep.pixelsHigh
    let bg = rep.colorAt(x: w / 2, y: h - 4)!
    func differs(_ c: NSColor) -> Bool {
        abs(c.redComponent - bg.redComponent) + abs(c.greenComponent - bg.greenComponent)
            + abs(c.blueComponent - bg.blueComponent) > 0.04
    }
    var last = h - 1  // bitmap rows are top-down
    scan: while last > 0 {
        for x in stride(from: 0, to: w, by: 4) where differs(rep.colorAt(x: x, y: last)!) { break scan }
        last -= 1
    }
    return image.cropping(to: CGRect(x: 0, y: 0, width: w, height: min(h, last + 28)))!
}

/// Lays shots out side by side with rounded corners and a soft shadow on transparency,
/// so the strip works on GitHub's light and dark backgrounds. All sizes are in pixels.
func strip(_ names: [String], gap: CGFloat = 48, radius: CGFloat = 28, pad: CGFloat = 56) throws -> Data {
    let shots = names.map { trimmed(load($0)) }
    let height = CGFloat(shots.map(\.height).max()!)
    let width = CGFloat(shots.map(\.width).reduce(0, +)) + gap * CGFloat(shots.count - 1) + pad * 2
    let ctx = CGContext(data: nil, width: Int(width), height: Int(height + pad * 2), bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var x = pad
    for shot in shots {
        // CG origin is bottom-left: top-align every shot.
        let rect = CGRect(x: x, y: pad + height - CGFloat(shot.height), width: CGFloat(shot.width), height: CGFloat(shot.height))
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(shot, in: rect)
        ctx.restoreGState()
        x += CGFloat(shot.width) + gap
    }
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

try strip(["receiver-dark", "tokyoNight-dark", "classicAmp-dark", "mac-light"]).write(to: output.appending(path: "themes.png"))
try strip(["settings-appearance"], radius: 18).write(to: output.appending(path: "settings-appearance.png"))
print("Wrote", output.path)
