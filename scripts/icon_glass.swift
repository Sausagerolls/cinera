// Glass-style icon variants plus a contact sheet.
// Usage: swift scripts/icon_glass.swift <output-dir>
import AppKit
import CoreGraphics

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let S: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let C = CGPoint(x: S / 2, y: S / 2)

func hex(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((h >> 16) & 0xFF) / 255, CGFloat((h >> 8) & 0xFF) / 255, CGFloat(h & 0xFF) / 255, a])!
}
func linear(_ c: CGContext, _ cols: [CGColor], _ a: CGPoint, _ b: CGPoint, _ locs: [CGFloat]? = nil) {
    c.drawLinearGradient(CGGradient(colorsSpace: space, colors: cols as CFArray, locations: locs)!, start: a, end: b,
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func radial(_ c: CGContext, _ cols: [CGColor], _ p: CGPoint, _ r: CGFloat, _ locs: [CGFloat]? = nil) {
    c.drawRadialGradient(CGGradient(colorsSpace: space, colors: cols as CFArray, locations: locs)!, startCenter: p, startRadius: 0,
                         endCenter: p, endRadius: r, options: [.drawsAfterEndLocation])
}
func play(_ c: CGPoint, _ h: CGFloat, corner: CGFloat = 0.17) -> CGPath {
    let w = h * 0.9
    let a = CGPoint(x: c.x - w * 0.42, y: c.y + h / 2), b = CGPoint(x: c.x + w * 0.58, y: c.y), d = CGPoint(x: c.x - w * 0.42, y: c.y - h / 2)
    let p = CGMutablePath(), r = h * corner
    p.move(to: CGPoint(x: (a.x + d.x) / 2, y: (a.y + d.y) / 2))
    p.addArc(tangent1End: a, tangent2End: b, radius: r)
    p.addArc(tangent1End: b, tangent2End: d, radius: r)
    p.addArc(tangent1End: d, tangent2End: a, radius: r)
    p.closeSubpath()
    return p
}

/// A frosted, Liquid-Glass-style pane in `path`: translucent fill, a
/// refracted copy of the background, top specular highlight, rim light.
func glass(_ c: CGContext, _ path: CGPath, tint: CGColor = hex(0xFFFFFF, 0.28), shadow: CGColor = hex(0x000000, 0.35),
           refract: ((CGContext) -> Void)? = nil, rim: CGFloat = 9) {
    let box = path.boundingBox
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -box.height * 0.05), blur: box.height * 0.12, color: shadow)
    c.addPath(path); c.setFillColor(hex(0xFFFFFF, 0.01)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(path); c.clip()
    if let refract {
        c.saveGState()
        c.translateBy(x: C.x, y: C.y); c.scaleBy(x: 1.18, y: 1.18); c.translateBy(x: -C.x - 30, y: -C.y + 20)
        refract(c)
        c.restoreGState()
    }
    c.setFillColor(tint); c.fill(box.insetBy(dx: -10, dy: -10))
    // top highlight
    linear(c, [hex(0xFFFFFF, 0.65), hex(0xFFFFFF, 0.08), hex(0xFFFFFF, 0)],
           CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.minX + box.width * 0.25, y: box.midY), [0, 0.55, 1])
    // bottom inner glow
    radial(c, [hex(0xFFFFFF, 0.22), hex(0xFFFFFF, 0)], CGPoint(x: box.midX, y: box.minY), box.width * 0.5)
    c.restoreGState()
    // rim
    c.saveGState()
    c.addPath(path); c.setLineWidth(rim); c.replacePathWithStrokedPath(); c.clip()
    linear(c, [hex(0xFFFFFF, 0.95), hex(0xFFFFFF, 0.25), hex(0xFFFFFF, 0.7)], CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.minY))
    c.restoreGState()
}

var made: [(String, CGImage)] = []
func make(_ title: String, _ draw: (CGContext) -> Void) {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx)
    let img = ctx.makeImage()!
    let file = "\(made.count + 1)-" + title.lowercased().replacingOccurrences(of: " ", with: "-") + ".png"
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent(file))
    made.append((title, img))
}

func blobs(_ c: CGContext, _ spots: [(UInt32, CGPoint, CGFloat)]) {
    for (col, p, r) in spots { radial(c, [hex(col, 0.95), hex(col, 0)], p, r) }
}

// 1. Sunset — the original, refined.
let sunset: (CGContext) -> Void = { c in
    linear(c, [hex(0xFF7A59), hex(0xF5B843), hex(0x8B5CF6)], CGPoint(x: 0, y: S), CGPoint(x: S, y: 0), [0, 0.45, 1])
    blobs(c, [(0xFFD27A, CGPoint(x: 260, y: 820), 420), (0xFF5F8A, CGPoint(x: 880, y: 860), 380)])
}
make("Sunset") { c in sunset(c); glass(c, play(CGPoint(x: S / 2 + 22, y: S / 2), 540), refract: sunset) }

// 2. Midnight — deep navy and violet with a cool glow.
let midnight: (CGContext) -> Void = { c in
    linear(c, [hex(0x0B1030), hex(0x1E1B4B), hex(0x3B1D5E)], CGPoint(x: 0, y: S), CGPoint(x: S, y: 0), [0, 0.5, 1])
    blobs(c, [(0x5B8CFF, CGPoint(x: 300, y: 300), 460), (0xC06BFF, CGPoint(x: 820, y: 780), 420)])
}
make("Midnight") { c in midnight(c); glass(c, play(CGPoint(x: S / 2 + 22, y: S / 2), 540), tint: hex(0xFFFFFF, 0.16), refract: midnight) }

// 3. Aurora — teal, indigo, pink.
let aurora: (CGContext) -> Void = { c in
    linear(c, [hex(0x0F766E), hex(0x312E81)], CGPoint(x: 0, y: 0), CGPoint(x: S, y: S))
    blobs(c, [(0x2DD4BF, CGPoint(x: 220, y: 760), 480), (0xF472B6, CGPoint(x: 860, y: 260), 460), (0x818CF8, CGPoint(x: 760, y: 900), 360)])
}
make("Aurora") { c in aurora(c); glass(c, play(CGPoint(x: S / 2 + 22, y: S / 2), 540), tint: hex(0xFFFFFF, 0.2), refract: aurora) }

// 4. Ember — cinema reds into amber.
let ember: (CGContext) -> Void = { c in
    linear(c, [hex(0x7F1D1D), hex(0xDC2626), hex(0xF59E0B)], CGPoint(x: 0, y: 0), CGPoint(x: S, y: S), [0, 0.5, 1])
    blobs(c, [(0xFDBA74, CGPoint(x: 820, y: 820), 420), (0x991B1B, CGPoint(x: 180, y: 200), 380)])
}
make("Ember") { c in ember(c); glass(c, play(CGPoint(x: S / 2 + 22, y: S / 2), 540), tint: hex(0xFFFFFF, 0.24), refract: ember) }

// 5. Graphite — monochrome, very Apple-pro.
let graphite: (CGContext) -> Void = { c in
    linear(c, [hex(0x3A3D45), hex(0x111216)], CGPoint(x: 0, y: S), CGPoint(x: S, y: 0))
    blobs(c, [(0xF5B843, CGPoint(x: 760, y: 300), 340)])
}
make("Graphite") { c in graphite(c); glass(c, play(CGPoint(x: S / 2 + 22, y: S / 2), 540), tint: hex(0xFFFFFF, 0.14), refract: graphite) }

// 6. Orb — glass disc with a cut-in play, over the sunset gradient.
make("Orb") { c in
    sunset(c)
    let disc = CGPath(ellipseIn: CGRect(x: 192, y: 192, width: 640, height: 640), transform: nil)
    glass(c, disc, tint: hex(0xFFFFFF, 0.22), refract: sunset)
    c.addPath(play(CGPoint(x: S / 2 + 18, y: S / 2), 260)); c.setFillColor(hex(0xFFFFFF, 0.95)); c.fillPath()
}

// 7. Screen — a glass "screen" rectangle with the play mark inside.
make("Screen") { c in
    midnight(c)
    let r = CGPath(roundedRect: CGRect(x: 150, y: 250, width: 724, height: 524), cornerWidth: 90, cornerHeight: 90, transform: nil)
    glass(c, r, tint: hex(0xFFFFFF, 0.14), refract: midnight)
    c.setShadow(offset: .zero, blur: 40, color: hex(0xF5B843, 0.9))
    c.addPath(play(CGPoint(x: S / 2 + 14, y: S / 2), 230)); c.setFillColor(hex(0xFFD27A)); c.fillPath()
}

// 8. Layers — two glass panes offset like stacked frames, play on top.
make("Layers") { c in
    aurora(c)
    let back = CGPath(roundedRect: CGRect(x: 250, y: 320, width: 560, height: 420), cornerWidth: 80, cornerHeight: 80, transform: nil)
    glass(c, back, tint: hex(0xFFFFFF, 0.12), refract: aurora)
    let front = CGPath(roundedRect: CGRect(x: 190, y: 250, width: 560, height: 420), cornerWidth: 80, cornerHeight: 80, transform: nil)
    glass(c, front, tint: hex(0xFFFFFF, 0.2), refract: aurora)
    c.addPath(play(CGPoint(x: 482, y: 460), 200)); c.setFillColor(hex(0xFFFFFF)); c.fillPath()
}

// 9. Prism — glass play with a rainbow refraction edge.
make("Prism") { c in
    graphite(c)
    let p = play(CGPoint(x: S / 2 + 22, y: S / 2), 540)
    c.saveGState()
    c.translateBy(x: 16, y: -14)
    c.addPath(p); c.setLineWidth(26); c.replacePathWithStrokedPath(); c.clip()
    linear(c, [hex(0xFF5F6D), hex(0xFFC371), hex(0x7CFFB2), hex(0x5BC0FF), hex(0xB16CFF)], CGPoint(x: 200, y: 800), CGPoint(x: 820, y: 220))
    c.restoreGState()
    glass(c, p, tint: hex(0xFFFFFF, 0.16), refract: graphite)
}

// Contact sheet (5 × 2 grid, last slot empty).
let cell: CGFloat = 260, pad: CGFloat = 44, label: CGFloat = 52, cols = 5, rows = 2
let W = CGFloat(cols) * cell + CGFloat(cols + 1) * pad, H = CGFloat(rows) * (cell + label) + CGFloat(rows + 1) * pad
let sheet = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.setFillColor(hex(0x1C1C1E)); sheet.fill(CGRect(x: 0, y: 0, width: W, height: H))
for (i, (title, img)) in made.enumerated() {
    let col = i % cols, row = i / cols
    let x = pad + CGFloat(col) * (cell + pad)
    let y = H - pad - CGFloat(row + 1) * (cell + label) - CGFloat(row) * pad + label
    let r = CGRect(x: x, y: y, width: cell, height: cell)
    let mask = CGPath(roundedRect: r, cornerWidth: cell * 0.225, cornerHeight: cell * 0.225, transform: nil)
    sheet.saveGState(); sheet.addPath(mask); sheet.clip(); sheet.draw(img, in: r); sheet.restoreGState()
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: sheet, flipped: false)
    let text = "\(i + 1). \(title)" as NSString
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.white]
    let size = text.size(withAttributes: attrs)
    text.draw(at: CGPoint(x: x + (cell - size.width) / 2, y: y - 40), withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()
}
try! NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!
    .write(to: outDir.appendingPathComponent("glass-contact-sheet.png"))
print("wrote \(made.count)")
