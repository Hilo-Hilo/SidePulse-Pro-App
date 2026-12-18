// Generate a macOS icon family with AppKit. Run from the project root.
import AppKit
import Foundation

func drawIcon(size: Int) -> Data {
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
    rep.size = NSSize(width: s, height: s)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let c = ctx.cgContext
    c.scaleBy(x: s / 1024, y: s / 1024)
    func color(_ n: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(n >> 16 & 255) / 255,
            green: CGFloat(n >> 8 & 255) / 255,
            blue: CGFloat(n & 255) / 255,
            alpha: 1
        )
    }
    let plate = NSBezierPath(
        roundedRect: NSRect(x: 97, y: 98, width: 830, height: 830), xRadius: 190, yRadius: 190)
    c.saveGState()
    c.setShadow(
        offset: CGSize(width: 0, height: -s * 0.017),
        blur: s * 0.031,
        color: NSColor.black.withAlphaComponent(0.38).cgColor
    )
    color(0x081626).setFill()
    plate.fill()
    c.restoreGState()
    NSGradient(colors: [color(0x071221), color(0x152D46), color(0x213D54)])!.draw(in: plate, angle: 78)
    plate.lineWidth = 9
    NSColor.white.withAlphaComponent(0.13).setStroke()
    plate.stroke()
    let heights: [CGFloat] = [150, 316, 510, 360, 212]
    let colors = [0x5E8BFF, 0x3EC6FF, 0x61F3EB, 0x5DE7BB, 0xA2F295]
    for i in 0..<5 {
        let h = heights[i]
        let path = NSBezierPath(
            roundedRect: NSRect(x: CGFloat(222 + i * 124), y: 512 - h / 2, width: 84, height: h),
            xRadius: 42,
            yRadius: 42
        )
        c.saveGState()
        let ink = color(colors[i])
        c.setShadow(offset: .zero, blur: s * 0.048, color: ink.withAlphaComponent(0.44).cgColor)
        ink.setFill()
        path.fill()
        c.restoreGState()
        NSGradient(starting: ink, ending: ink.blended(withFraction: 0.33, of: .white)!)!.draw(
            in: path, angle: 90)
    }
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let base = URL(fileURLWithPath: "App/Assets.xcassets")
let folder = base.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let info: [String: Any] = ["version": 1, "author": "xcode"]
let entries = try [16, 32, 128, 256, 512].flatMap { (size: Int) -> [[String: String]] in
    try (1...2).map { (scale: Int) -> [String: String] in
        let filename = "Pulse-\(size)@\(scale)x.png"
        try drawIcon(size: size * scale).write(to: folder.appendingPathComponent(filename))
        return ["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": filename]
    }
}

for (url, json) in [(folder, ["images": entries, "info": info] as [String: Any]), (base, ["info": info])] {
    try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        .write(to: url.appendingPathComponent("Contents.json"))
}
