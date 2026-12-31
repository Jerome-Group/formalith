import AppKit
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 4 else {
    fatalError("Usage: swift bin/icon.swift <app-icon.png> <output.iconset> <brand.png>")
}
guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      CGImageSourceGetType(source) as String? == UTType.png.identifier,
      let mark = CGImageSourceCreateImageAtIndex(source, 0, nil),
      mark.width == 1024, mark.height == 1024,
      [.none, .noneSkipFirst, .noneSkipLast].contains(mark.alphaInfo) else {
    fputs("The shared app icon must be a 1024 × 1024 PNG without an alpha channel.\n", stderr)
    exit(1)
}
let destination = URL(fileURLWithPath: args[2])

func render(_ url: URL, width: Int, mac: Bool) throws {
    let info: CGImageAlphaInfo = mac ? .premultipliedLast : .noneSkipLast
    guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
          let canvas = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: rgb, bitmapInfo: info.rawValue),
          let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Cannot create \(url.lastPathComponent)")
    }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
    canvas.interpolationQuality = .high
    canvas.scaleBy(x: CGFloat(width) / 1024, y: CGFloat(width) / 1024)
    let box = CGRect(x: 0, y: 0, width: 1024, height: 1024).insetBy(dx: mac ? 92 : 0, dy: mac ? 92 : 0)
    if mac {
        let path = NSBezierPath(roundedRect: box, xRadius: 184, yRadius: 184)
        canvas.saveGState()
        canvas.setShadow(offset: CGSize(width: 0, height: -11), blur: 24, color: CGColor(gray: 0, alpha: 0.26))
        path.fill()
        canvas.restoreGState()
        path.addClip()
    }
    canvas.draw(mark, in: box)
    guard let image = canvas.makeImage() else { fatalError("Cannot render the app icon.") }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { fatalError("Cannot save \(url.lastPathComponent)") }
}

try render(URL(fileURLWithPath: args[3]), width: 256, mac: false)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        try render(destination.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"), width: size * scale, mac: true)
    }
}
