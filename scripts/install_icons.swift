// Installs the glass icons into both asset catalogs.
// iOS: AppIcon (Sunset) + AppIcon-<Name> alternates + IconPreview-<Name> images.
// Mac: AppIcon (Sunset, masked with Mac margins) + DockIcon-<Name> images.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let src = root.appendingPathComponent("Icon Concepts/Glass")
let ios = root.appendingPathComponent("Cinera/Assets.xcassets")
let mac = root.appendingPathComponent("Cinera-mac/Assets.xcassets")
let fm = FileManager.default
let names = ["Sunset", "Midnight", "Aurora", "Ember", "Graphite"]
let files = ["1-sunset", "2-midnight", "3-aurora", "4-ember", "5-graphite"]

func png(_ img: CGImage, to url: URL) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: url)
}
func load(_ url: URL) -> CGImage {
    let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(src, 0, nil)!
}
func resized(_ img: CGImage, _ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: px, height: px))
    return ctx.makeImage()!
}
/// Mac icon grid: 824pt rounded square centred in 1024 with a soft shadow.
func macStyle(_ img: CGImage) -> CGImage {
    let S: CGFloat = 1024, inset: CGFloat = 100
    let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let r = CGRect(x: inset, y: inset, width: S - inset * 2, height: S - inset * 2)
    let path = CGPath(roundedRect: r, cornerWidth: r.width * 0.225, cornerHeight: r.width * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.45))
    ctx.addPath(path); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(path); ctx.clip()
    ctx.draw(img, in: r)
    return ctx.makeImage()!
}
func write(_ json: String, _ dir: URL) {
    try! json.write(to: dir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}
func reset(_ dir: URL) {
    try? fm.removeItem(at: dir)
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
}

for (i, name) in names.enumerated() {
    let img = load(src.appendingPathComponent(files[i] + ".png"))
    // iOS app icon set
    let setName = i == 0 ? "AppIcon" : "AppIcon-\(name)"
    let set = ios.appendingPathComponent("\(setName).appiconset")
    reset(set)
    png(resized(img, 1024), to: set.appendingPathComponent("icon.png"))
    write("""
    {"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}
    """, set)
    // iOS preview image for the picker
    let prev = ios.appendingPathComponent("IconPreview-\(name).imageset")
    reset(prev)
    png(resized(img, 360), to: prev.appendingPathComponent("preview.png"))
    write("""
    {"images":[{"filename":"preview.png","idiom":"universal"}],"info":{"author":"xcode","version":1}}
    """, prev)
    // Mac
    let styled = macStyle(img)
    if i == 0 {
        let mset = mac.appendingPathComponent("AppIcon.appiconset")
        reset(mset)
        var entries: [String] = []
        for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
            let px = pt * scale
            let file = "mac_\(px).png"
            if !fm.fileExists(atPath: mset.appendingPathComponent(file).path) { png(resized(styled, px), to: mset.appendingPathComponent(file)) }
            entries.append(#"{"filename":"\#(file)","idiom":"mac","scale":"\#(scale)x","size":"\#(pt)x\#(pt)"}"#)
        }
        write(#"{"images":[\#(entries.joined(separator: ","))],"info":{"author":"xcode","version":1}}"#, mset)
    }
    let dock = mac.appendingPathComponent("DockIcon-\(name).imageset")
    reset(dock)
    png(resized(styled, 512), to: dock.appendingPathComponent("dock.png"))
    write("""
    {"images":[{"filename":"dock.png","idiom":"universal"}],"info":{"author":"xcode","version":1}}
    """, dock)
}
print("installed \(names.count) icons")
