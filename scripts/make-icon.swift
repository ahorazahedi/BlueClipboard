// Draws the app icon. Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let folder = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let s = CGFloat(px)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: NSRect(x: x * s, y: y * s, width: w * s, height: h * s), xRadius: r * s, yRadius: r * s)
        }
        let blue = NSColor(red: 0.10, green: 0.36, blue: 0.86, alpha: 1)
        blue.setFill(); box(0.1, 0.1, 0.8, 0.8, 0.18).fill()
        NSColor(white: 1, alpha: 0.45).setFill(); box(0.35, 0.29, 0.38, 0.47, 0.05).fill()
        NSColor.white.setFill(); box(0.27, 0.22, 0.38, 0.47, 0.05).fill()
        blue.setFill()
        box(0.37, 0.64, 0.18, 0.08, 0.03).fill()
        for (y, w) in [(0.52, 0.24), (0.43, 0.24), (0.34, 0.15)] { box(0.34, y, w, 0.035, 0.017).fill() }
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: "\(folder)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
