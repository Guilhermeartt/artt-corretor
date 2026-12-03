import Cocoa

guard CommandLine.arguments.count == 2 else { exit(1) }
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(2) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let extent = CGFloat(pixels)
        let box = NSRect(x: extent * 0.08, y: extent * 0.08, width: extent * 0.84, height: extent * 0.84)
        let background = NSBezierPath(roundedRect: box, xRadius: extent * 0.2, yRadius: extent * 0.2)
        NSColor(calibratedRed: 0.06, green: 0.086, blue: 0.133, alpha: 1).setFill()
        background.fill()
        let word = (points <= 32 ? "a" : "artt") as NSString
        let font = NSFont.systemFont(ofSize: extent * (points <= 32 ? 0.61 : 0.34), weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(calibratedRed: 0.22, green: 0.81, blue: 0.72, alpha: 1)]
        let size = word.size(withAttributes: attributes)
        word.draw(at: NSPoint(x: (extent - size.width) / 2, y: (extent - size.height) / 2 + extent * 0.03), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        guard let data = bitmap.representation(using: .png, properties: [:]) else { exit(3) }
        try data.write(to: directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}
