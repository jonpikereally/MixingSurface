// Draws the app icon: eight faders at different heights under lit displays.
//   swiftc -o make_icon tools/make_icon.swift && ./make_icon <dir>/AppIcon.iconset
//   python3 tools/pack_icns.py <dir>/AppIcon.iconset Resources/AppIcon.icns
import AppKit

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }
func fill(_ r: NSRect, _ radius: CGFloat, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill() }

func draw() {
    let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: rgb(52, 58, 70), ending: rgb(20, 22, 28))?.draw(in: bg, angle: -90)
    let heights: [CGFloat] = [0.55, 0.78, 0.40, 0.66, 0.78]
    let colours = [rgb(255, 92, 92), rgb(255, 208, 70), rgb(90, 220, 130), rgb(90, 180, 255), rgb(245, 245, 250)]
    for i in 0..<5 {
        let x = 212 + CGFloat(i) * 150
        fill(NSRect(x: x - 50, y: 730, width: 100, height: 74), 14, colours[i])
        fill(NSRect(x: x - 34, y: 775, width: 68, height: 11), 5, rgb(20, 24, 30, 0.75))
        fill(NSRect(x: x - 34, y: 750, width: 44, height: 11), 5, rgb(20, 24, 30, 0.55))
        fill(NSRect(x: x - 7, y: 215, width: 14, height: 460), 7, rgb(0, 0, 0, 0.65))
        let y = 215 + heights[i] * 460
        fill(NSRect(x: x - 46, y: y - 45, width: 92, height: 90), 14, rgb(205, 210, 220))
        fill(NSRect(x: x - 46, y: y - 5, width: 92, height: 10), 2, rgb(40, 44, 54))
    }
}
let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let ctx = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    draw()
    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: out.appendingPathComponent("icon_\(name).png"))
}
