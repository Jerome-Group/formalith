import AppKit

let input = CommandLine.arguments[1]
let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
guard let mark = NSImage(contentsOfFile: input) else { fatalError("Missing icon artwork") }
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let width = size * scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("Unable to draw icon") }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        context.cgContext.scaleBy(x: CGFloat(width) / 1024, y: CGFloat(width) / 1024)
        let box = NSRect(x: 92, y: 92, width: 840, height: 840)
        let path = NSBezierPath(roundedRect: box, xRadius: 184, yRadius: 184)
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -11)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
        shadow.set()
        NSColor.black.set()
        path.fill()
        path.addClip()
        mark.draw(in: box)
        context.flushGraphics()
        let suffix = scale == 1 ? "" : "@2x"
        let url = destination.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        guard let bytes = rep.representation(using: .png, properties: [:]) else { fatalError("Unable to encode icon") }
        try bytes.write(to: url)
    }
}
