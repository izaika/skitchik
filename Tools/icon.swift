// Draws the app icon: swift Tools/icon.swift <output.iconset>
import AppKit

let directory = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

/// Drawn on a 1024 x 1024 canvas.
func draw() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.83, green: 0.05, blue: 0.22, alpha: 1),
               ending: NSColor(srgbRed: 1.00, green: 0.36, blue: 0.45, alpha: 1))!.draw(in: tile, angle: 90)

    // An arrow pointing up and to the right, built along the x axis and then rotated.
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: -300, y: 22))
    arrow.line(to: NSPoint(x: 50, y: 66))
    arrow.line(to: NSPoint(x: 15, y: 175))
    arrow.line(to: NSPoint(x: 310, y: 0))
    arrow.line(to: NSPoint(x: 15, y: -175))
    arrow.line(to: NSPoint(x: 50, y: -66))
    arrow.line(to: NSPoint(x: -300, y: -22))
    arrow.curve(to: NSPoint(x: -300, y: 22), controlPoint1: NSPoint(x: -335, y: -22),
                controlPoint2: NSPoint(x: -335, y: 22))
    arrow.close()
    var transform = AffineTransform(translationByX: 512, byY: 512)
    transform.rotate(byDegrees: 45)
    arrow.transform(using: transform)
    NSColor.white.setFill()
    arrow.fill()
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let shrink = CGFloat(side) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: shrink, y: shrink)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: "\(directory)/\(name)"))
    }
}
