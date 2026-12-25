// Usage: swift make-icon.swift <knight.svg> <output.iconset>
import AppKit
let piece = NSImage(contentsOfFile: CommandLine.arguments[1])!
let folder = CommandLine.arguments[2]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale, s = CGFloat(px)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let plate = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
        NSColor(red: 0.37, green: 0.50, blue: 0.53, alpha: 1).setFill()
        NSBezierPath(roundedRect: plate, xRadius: s * 0.18, yRadius: s * 0.18).fill()
        piece.draw(in: plate.insetBy(dx: s * 0.07, dy: s * 0.07))
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: "\(folder)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
