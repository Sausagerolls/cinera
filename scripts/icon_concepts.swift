// Renders app icon concepts plus a contact sheet.
// Usage: swift scripts/icon_concepts.swift <output-dir>
import AppKit
import CoreGraphics

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let S: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
func hex(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    rgb(CGFloat((h >> 16) & 0xFF) / 255, CGFloat((h >> 8) & 0xFF) / 255, CGFloat(h & 0xFF) / 255, a)
}
func linear(_ c: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint, locs: [CGFloat]? = nil) {
    let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)!
    c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func radial(_ c: CGContext, _ colors: [CGColor], at p: CGPoint, r: CGFloat, locs: [CGFloat]? = nil) {
    let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)!
    c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [.drawsAfterEndLocation])
}
/// Rounded play triangle centred on `c` with height `h`.
func playPath(center c: CGPoint, height h: CGFloat, corner: CGFloat = 0.12) -> CGPath {
    let w = h * 0.9
    let a = CGPoint(x: c.x - w * 0.42, y: c.y + h / 2)
    let b = CGPoint(x: c.x + w * 0.58, y: c.y)
    let d = CGPoint(x: c.x - w * 0.42, y: c.y - h / 2)
    let p = CGMutablePath()
    let r = h * corner
    p.move(to: CGPoint(x: (a.x + d.x) / 2, y: (a.y + d.y) / 2))
    p.addArc(tangent1End: a, tangent2End: b, radius: r)
    p.addArc(tangent1End: b, tangent2End: d, radius: r)
    p.addArc(tangent1End: d, tangent2End: a, radius: r)
    p.closeSubpath()
    return p
}

func render(_ name: String, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx)
    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent("\(name).png"))
    return img
}

let center = CGPoint(x: S / 2, y: S / 2)
var concepts: [(String, String, CGImage)] = []

// 1. Marquee — bulb-lit frame around a play mark, cinema gold on oxblood.
concepts.append(("1-marquee", "Marquee", render("1-marquee") { c in
    linear(c, [hex(0x3A0D12), hex(0x14060A)], from: CGPoint(x: 0, y: S), to: CGPoint(x: S, y: 0))
    radial(c, [hex(0xFFB547, 0.35), hex(0xFFB547, 0)], at: center, r: 520)
    let frame = CGRect(x: 190, y: 250, width: 644, height: 524)
    c.addPath(CGPath(roundedRect: frame, cornerWidth: 70, cornerHeight: 70, transform: nil))
    c.setStrokeColor(hex(0xF5B843)); c.setLineWidth(26); c.strokePath()
    // bulbs
    let inset = frame.insetBy(dx: -2, dy: -2)
    let perimeter: [(CGPoint, CGPoint, Int)] = [
        (CGPoint(x: inset.minX + 70, y: inset.maxY), CGPoint(x: inset.maxX - 70, y: inset.maxY), 7),
        (CGPoint(x: inset.minX + 70, y: inset.minY), CGPoint(x: inset.maxX - 70, y: inset.minY), 7),
        (CGPoint(x: inset.minX, y: inset.minY + 70), CGPoint(x: inset.minX, y: inset.maxY - 70), 5),
        (CGPoint(x: inset.maxX, y: inset.minY + 70), CGPoint(x: inset.maxX, y: inset.maxY - 70), 5),
    ]
    for (a, b, n) in perimeter {
        for i in 0..<n {
            let t = CGFloat(i) / CGFloat(n - 1)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            radial(c, [hex(0xFFF2C4), hex(0xFFC65A, 0.9), hex(0xFFB547, 0)], at: p, r: 34, locs: [0, 0.45, 1])
        }
    }
    c.addPath(playPath(center: CGPoint(x: S / 2 + 10, y: S / 2), height: 260))
    c.setFillColor(hex(0xFFE7A8)); c.fillPath()
}))

// 2. Reel — film reel whose centre hub is a play button.
concepts.append(("2-reel", "Reel", render("2-reel") { c in
    linear(c, [hex(0xF7C14C), hex(0xE07A1F)], from: CGPoint(x: 0, y: S), to: CGPoint(x: S, y: 0))
    c.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: hex(0x5A2200, 0.45))
    c.addEllipse(in: CGRect(x: 172, y: 172, width: 680, height: 680))
    c.setFillColor(hex(0x1B1416)); c.fillPath()
    c.setShadow(offset: .zero, blur: 0)
    for i in 0..<6 {
        let a = CGFloat(i) * .pi / 3 + .pi / 6
        let p = CGPoint(x: center.x + cos(a) * 205, y: center.y + sin(a) * 205)
        c.addEllipse(in: CGRect(x: p.x - 82, y: p.y - 82, width: 164, height: 164))
    }
    c.setFillColor(hex(0xF0A238)); c.fillPath()
    c.setStrokeColor(hex(0x2C2226)); c.setLineWidth(14)
    c.addEllipse(in: CGRect(x: 300, y: 300, width: 424, height: 424)); c.strokePath()
    c.addPath(playPath(center: CGPoint(x: S / 2 + 8, y: S / 2), height: 150))
    c.setFillColor(hex(0xFFF4DC)); c.fillPath()
}))

// 3. Beam — projector light cone cutting through darkness onto a play mark.
concepts.append(("3-beam", "Projector Beam", render("3-beam") { c in
    linear(c, [hex(0x0E1020), hex(0x05060C)], from: CGPoint(x: 0, y: S), to: CGPoint(x: 0, y: 0))
    c.saveGState()
    let cone = CGMutablePath()
    cone.move(to: CGPoint(x: 150, y: 870))
    cone.addLine(to: CGPoint(x: 930, y: 640))
    cone.addLine(to: CGPoint(x: 930, y: 150))
    cone.closeSubpath()
    c.addPath(cone); c.clip()
    linear(c, [hex(0xBFD9FF, 0.75), hex(0x6E8FFF, 0.18), hex(0x6E8FFF, 0.04)],
           from: CGPoint(x: 150, y: 870), to: CGPoint(x: 930, y: 400))
    c.restoreGState()
    radial(c, [hex(0xFFFFFF), hex(0xBFD9FF, 0.6), hex(0x6E8FFF, 0)], at: CGPoint(x: 150, y: 870), r: 110, locs: [0, 0.3, 1])
    c.setShadow(offset: .zero, blur: 50, color: hex(0x9FC0FF, 0.9))
    c.addPath(playPath(center: CGPoint(x: 620, y: 420), height: 300))
    c.setFillColor(hex(0xFFFFFF)); c.fillPath()
}))

// 4. Ticket — admit-one stub, slightly tilted.
concepts.append(("4-ticket", "Ticket", render("4-ticket") { c in
    linear(c, [hex(0x1E1A22), hex(0x0C0A0E)], from: CGPoint(x: 0, y: S), to: CGPoint(x: S, y: 0))
    radial(c, [hex(0xF5B843, 0.25), hex(0xF5B843, 0)], at: center, r: 560)
    c.saveGState()
    c.translateBy(x: center.x, y: center.y)
    c.rotate(by: -0.18)
    let r = CGRect(x: -330, y: -190, width: 660, height: 380)
    let t = CGMutablePath()
    t.addRoundedRect(in: r, cornerWidth: 46, cornerHeight: 46)
    t.addEllipse(in: CGRect(x: r.minX - 55, y: -55, width: 110, height: 110))
    t.addEllipse(in: CGRect(x: r.maxX - 55, y: -55, width: 110, height: 110))
    c.setShadow(offset: CGSize(width: 0, height: -20), blur: 40, color: hex(0x000000, 0.6))
    c.addPath(t)
    c.setFillColor(hex(0xF5B843))
    c.fillPath(using: .evenOdd)
    c.setShadow(offset: .zero, blur: 0)
    c.setStrokeColor(hex(0x8A5A12, 0.8)); c.setLineWidth(8); c.setLineDash(phase: 0, lengths: [22, 18])
    c.move(to: CGPoint(x: 150, y: r.minY + 30)); c.addLine(to: CGPoint(x: 150, y: r.maxY - 30)); c.strokePath()
    c.setLineDash(phase: 0, lengths: [])
    c.addPath(playPath(center: CGPoint(x: -80, y: 0), height: 190))
    c.setFillColor(hex(0x2A1A0A)); c.fillPath()
    c.restoreGState()
}))

// 5. Aperture C — monogram "C" ring like a lens, play inside. Cool teal.
concepts.append(("5-aperture", "Aperture C", render("5-aperture") { c in
    linear(c, [hex(0x14B8A6), hex(0x1E3A8A)], from: CGPoint(x: 0, y: S), to: CGPoint(x: S, y: 0))
    radial(c, [hex(0xFFFFFF, 0.25), hex(0xFFFFFF, 0)], at: CGPoint(x: 300, y: 760), r: 500)
    c.setLineCap(.round)
    c.setLineWidth(96)
    c.setStrokeColor(hex(0xFFFFFF))
    c.addArc(center: center, radius: 300, startAngle: .pi * 0.28, endAngle: -.pi * 0.28, clockwise: false)
    c.strokePath()
    c.addPath(playPath(center: CGPoint(x: S / 2 + 18, y: S / 2), height: 230))
    c.setFillColor(hex(0xFFFFFF)); c.fillPath()
}))

// 6. Curtain — velvet curtains parting on a glowing screen.
concepts.append(("6-curtain", "Curtain Call", render("6-curtain") { c in
    linear(c, [hex(0x120508), hex(0x050203)], from: CGPoint(x: 0, y: S), to: CGPoint(x: 0, y: 0))
    radial(c, [hex(0xFFE3A3, 0.9), hex(0xFFB547, 0.25), hex(0xFFB547, 0)], at: CGPoint(x: S / 2, y: 470), r: 380, locs: [0, 0.4, 1])
    for side in [-1.0, 1.0] as [CGFloat] {
        let p = CGMutablePath()
        let edge: CGFloat = side < 0 ? 0 : S
        p.move(to: CGPoint(x: edge, y: S))
        p.addLine(to: CGPoint(x: S / 2 + side * 110, y: S))
        p.addCurve(to: CGPoint(x: S / 2 + side * 330, y: 0),
                   control1: CGPoint(x: S / 2 + side * 130, y: 600), control2: CGPoint(x: S / 2 + side * 340, y: 320))
        p.addLine(to: CGPoint(x: edge, y: 0))
        p.closeSubpath()
        c.saveGState()
        c.addPath(p); c.clip()
        let x0: CGFloat = side < 0 ? 0 : S / 2
        for k in 0..<5 {
            let fx = x0 + CGFloat(k) * (S / 10)
            linear(c, [hex(0xB3122E), hex(0x5A0817), hex(0xB3122E)], from: CGPoint(x: fx, y: 0), to: CGPoint(x: fx + S / 10, y: 0))
            if k < 4 { c.saveGState(); c.clip(to: CGRect(x: fx + S / 10, y: 0, width: S, height: S)) }
        }
        for _ in 0..<4 { c.restoreGState() }
        c.restoreGState()
    }
    c.setFillColor(hex(0x7A0B1F)); c.fill(CGRect(x: 0, y: S - 120, width: S, height: 120))
    c.addPath(playPath(center: CGPoint(x: S / 2 + 8, y: 470), height: 190))
    c.setFillColor(hex(0xFFFFFF)); c.fillPath()
}))

// 7. Glass — frosted play shape over a warm aurora (Liquid Glass feel).
concepts.append(("7-glass", "Glass", render("7-glass") { c in
    linear(c, [hex(0xFF7A59), hex(0xF5B843), hex(0x8B5CF6)], from: CGPoint(x: 0, y: S), to: CGPoint(x: S, y: 0), locs: [0, 0.45, 1])
    radial(c, [hex(0xFFFFFF, 0.35), hex(0xFFFFFF, 0)], at: CGPoint(x: 260, y: 820), r: 420)
    let play = playPath(center: CGPoint(x: S / 2 + 20, y: S / 2), height: 520, corner: 0.16)
    c.setShadow(offset: CGSize(width: 0, height: -24), blur: 60, color: hex(0x3B0A45, 0.45))
    c.addPath(play); c.setFillColor(hex(0xFFFFFF, 0.38)); c.fillPath()
    c.setShadow(offset: .zero, blur: 0)
    c.saveGState()
    c.addPath(play); c.clip()
    linear(c, [hex(0xFFFFFF, 0.55), hex(0xFFFFFF, 0.05)], from: CGPoint(x: 0, y: 780), to: CGPoint(x: 0, y: 400))
    c.restoreGState()
    c.addPath(play); c.setStrokeColor(hex(0xFFFFFF, 0.85)); c.setLineWidth(10); c.strokePath()
}))

// 8. Frames — stacked film frames fanned out, play on the front one.
concepts.append(("8-frames", "Film Frames", render("8-frames") { c in
    linear(c, [hex(0x262A33), hex(0x0E1014)], from: CGPoint(x: 0, y: S), to: CGPoint(x: S, y: 0))
    let colors: [UInt32] = [0x8B5CF6, 0xF26B5B, 0xF5B843]
    for (i, col) in colors.enumerated() {
        c.saveGState()
        c.translateBy(x: center.x, y: center.y)
        c.rotate(by: CGFloat(i - 2) * -0.16)
        c.translateBy(x: CGFloat(i - 2) * -30, y: CGFloat(i - 2) * 26)
        let r = CGRect(x: -290, y: -190, width: 580, height: 380)
        c.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: hex(0x000000, 0.55))
        c.addPath(CGPath(roundedRect: r, cornerWidth: 44, cornerHeight: 44, transform: nil))
        c.setFillColor(hex(col)); c.fillPath()
        c.setShadow(offset: .zero, blur: 0)
        for k in 0..<7 {
            let x = r.minX + 50 + CGFloat(k) * 80
            c.addPath(CGPath(roundedRect: CGRect(x: x, y: r.maxY - 52, width: 40, height: 26), cornerWidth: 7, cornerHeight: 7, transform: nil))
            c.addPath(CGPath(roundedRect: CGRect(x: x, y: r.minY + 26, width: 40, height: 26), cornerWidth: 7, cornerHeight: 7, transform: nil))
        }
        c.setFillColor(hex(0x000000, 0.28)); c.fillPath()
        if i == 2 {
            c.addPath(playPath(center: CGPoint(x: 12, y: 0), height: 170))
            c.setFillColor(hex(0x2A1A0A)); c.fillPath()
        }
        c.restoreGState()
    }
}))

// Contact sheet: icons masked as rounded squares with labels, 4 × 2.
let cell: CGFloat = 300, pad: CGFloat = 50, label: CGFloat = 56
let cols = 4, rows = 2
let W = CGFloat(cols) * cell + CGFloat(cols + 1) * pad
let H = CGFloat(rows) * (cell + label) + CGFloat(rows + 1) * pad
let sheet = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.setFillColor(hex(0x1C1C1E)); sheet.fill(CGRect(x: 0, y: 0, width: W, height: H))
for (i, (_, title, img)) in concepts.enumerated() {
    let col = i % cols, row = i / cols
    let x = pad + CGFloat(col) * (cell + pad)
    let y = H - pad - CGFloat(row + 1) * (cell + label) - CGFloat(row) * pad + label
    let r = CGRect(x: x, y: y, width: cell, height: cell)
    sheet.saveGState()
    sheet.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: hex(0x000000, 0.6))
    sheet.addPath(CGPath(roundedRect: r, cornerWidth: cell * 0.225, cornerHeight: cell * 0.225, transform: nil))
    sheet.setFillColor(hex(0x000000)); sheet.fillPath()
    sheet.restoreGState()
    sheet.saveGState()
    sheet.addPath(CGPath(roundedRect: r, cornerWidth: cell * 0.225, cornerHeight: cell * 0.225, transform: nil))
    sheet.clip()
    sheet.draw(img, in: r)
    sheet.restoreGState()
    let ns = NSGraphicsContext(cgContext: sheet, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ns
    let text = "\(i + 1). \(title)" as NSString
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: NSColor.white]
    let size = text.size(withAttributes: attrs)
    text.draw(at: CGPoint(x: x + (cell - size.width) / 2, y: y - 44), withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()
}
let rep = NSBitmapImageRep(cgImage: sheet.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent("contact-sheet.png"))
print("wrote \(concepts.count) concepts")
