// Renders a placeholder app icon: a gold marquee gradient with a play mark.
// Usage: swift scripts/make_icon.swift <out.png> [mac]
import AppKit

let args = CommandLine.arguments
let out = args[1]
let mac = args.count > 2
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let inset: CGFloat = mac ? 100 : 0
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let radius = mac ? rect.width * 0.225 : 0
let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
if mac {
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: NSColor.black.withAlphaComponent(0.45).cgColor)
}
ctx.addPath(path)
ctx.setFillColor(NSColor(red: 0.06, green: 0.055, blue: 0.065, alpha: 1).cgColor)
ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0)
ctx.saveGState()
ctx.addPath(path); ctx.clip()
let space = CGColorSpaceCreateDeviceRGB()
let glow = CGGradient(colorsSpace: space, colors: [
    NSColor(red: 1.0, green: 0.80, blue: 0.36, alpha: 0.95).cgColor,
    NSColor(red: 0.85, green: 0.45, blue: 0.12, alpha: 0.0).cgColor] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: rect.midX, y: rect.midY + rect.height * 0.08), startRadius: 0,
                       endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: rect.width * 0.62, options: [])
// Film frame
let frame = rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.27)
let fp = CGPath(roundedRect: frame, cornerWidth: frame.height * 0.16, cornerHeight: frame.height * 0.16, transform: nil)
ctx.addPath(fp)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
ctx.setLineWidth(rect.width * 0.035)
ctx.strokePath()
// Play triangle
let c = CGPoint(x: frame.midX + frame.width * 0.03, y: frame.midY)
let h = frame.height * 0.46
let tri = CGMutablePath()
tri.move(to: CGPoint(x: c.x - h * 0.42, y: c.y + h / 2))
tri.addLine(to: CGPoint(x: c.x + h * 0.5, y: c.y))
tri.addLine(to: CGPoint(x: c.x - h * 0.42, y: c.y - h / 2))
tri.closeSubpath()
ctx.addPath(tri)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillPath()
ctx.restoreGState()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
