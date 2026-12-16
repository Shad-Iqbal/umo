import AppKit
// Draws the app icon: white clipboard glyph on a teal rounded square.
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    let box = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: box, xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.62, blue: 0.56, alpha: 1), NSColor(srgbRed: 0.04, green: 0.36, blue: 0.34, alpha: 1)])!.draw(in: shape, angle: -90)
    let cfg = NSImage.SymbolConfiguration(pointSize: 430, weight: .medium).applying(.init(paletteColors: [.white]))
    if let glyph = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
        let s = glyph.size
        glyph.draw(in: NSRect(x: (size - s.width) / 2, y: (size - s.height) / 2, width: s.width, height: s.height))
    }
    return true
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: size, height: size)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
img.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
