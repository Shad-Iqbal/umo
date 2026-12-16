import AppKit

/// Upload and download speed from the network interfaces' byte counters, read once a second.
final class NetMeter {
    static let shared = NetMeter()
    var onRate: (_ up: Double, _ down: Double) -> Void = { _, _ in }   // bytes per second
    private var timer: Timer?
    private var last: [String: (rx: UInt32, tx: UInt32)] = [:]
    private var lastTime = Date()

    func run(_ on: Bool) {
        guard on != (timer != nil) else { return }
        if on {
            last = NetMeter.counters(); lastTime = Date()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
            timer?.tolerance = 0.3
        } else {
            timer?.invalidate(); timer = nil
        }
    }

    private func tick() {
        let now = NetMeter.counters(), time = Date()
        let seconds = max(time.timeIntervalSince(lastTime), 0.1)
        var rx = 0.0, tx = 0.0
        for (name, c) in now {
            guard let old = last[name] else { continue }
            rx += Double(c.rx &- old.rx); tx += Double(c.tx &- old.tx)   // the counters are 32-bit and wrap
        }
        last = now; lastTime = time
        onRate(tx / seconds, rx / seconds)
    }

    static let symbol = "list.clipboard"
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    private static let textWidth = ["↓ 999 KB/s", "↓ 9.9 MB/s", "↓ 999 MB/s"].map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max()!.rounded(.up)

    /// The menu bar picture: upload over download, with umo's clipboard symbol in front when `icon` is set.
    /// A template image, so the menu bar tints it for light and dark. Fixed width, so the menu bar doesn't shift.
    static func barImage(icon: Bool, up: Double, down: Double) -> NSImage {
        let lines = ["↑ " + rate(up), "↓ " + rate(down)]
        let mark = icon ? NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) : nil
        let lead = mark.map { $0.size.width + 5 } ?? 0
        let size = NSSize(width: (lead + textWidth).rounded(.up), height: NSStatusBar.system.thickness)
        let image = NSImage(size: size, flipped: true) { rect in
            if let mark {
                mark.draw(in: NSRect(x: 0, y: ((rect.height - mark.size.height) / 2).rounded(), width: mark.size.width, height: mark.size.height),
                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let style = NSMutableParagraphStyle(); style.alignment = icon ? .left : .right   // beside the icon, start next to it
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: style, .foregroundColor: NSColor.black]
            let lineHeight: CGFloat = 10, top = (rect.height - lineHeight * 2) / 2
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(in: NSRect(x: lead, y: top + CGFloat(i) * lineHeight - 1, width: textWidth, height: lineHeight + 2), withAttributes: attrs)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "umo, up \(rate(up)), down \(rate(down))"
        return image
    }

    /// "0 KB/s", "640 KB/s", "2.4 MB/s", "38 MB/s". Decimal units, like Finder.
    static func rate(_ bytesPerSecond: Double) -> String {
        let kb = bytesPerSecond / 1000
        if kb < 999.5 { return "\(Int(kb.rounded())) KB/s" }
        let mb = kb / 1000
        if mb < 9.95 { return String(format: "%.1f MB/s", mb) }
        if mb < 999.5 { return "\(Int(mb.rounded())) MB/s" }
        return String(format: "%.1f GB/s", mb / 1000)
    }

    /// Bytes in and out so far on each Wi-Fi or Ethernet interface ("en…") that is up.
    /// Leaves out loopback, VPN tunnels and AirDrop, whose traffic would otherwise be counted twice.
    static func counters() -> [String: (rx: UInt32, tx: UInt32)] {
        var out: [String: (rx: UInt32, tx: UInt32)] = [:]
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return out }
        defer { freeifaddrs(list) }
        var p = list
        while let a = p?.pointee {
            p = a.ifa_next
            let name = String(cString: a.ifa_name)
            guard name.hasPrefix("en"), a.ifa_flags & UInt32(IFF_UP) != 0, a.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let data = a.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            out[name] = (data.ifi_ibytes, data.ifi_obytes)
        }
        return out
    }

    /// Test hook (`umo --shot out.png --meter [--bar icon|speed|both]`): the menu bar picture after a few real readings.
    /// The menu bar draws status items itself and can't be captured from here, so this tints the picture the way
    /// the menu bar does, on a plain background in the menu bar's colour.
    func debugShot(to path: String, look: BarLook) {
        var rates = (up: 0.0, down: 0.0)
        onRate = { rates = ($0, $1) }
        run(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let image = look == .icon ? NSImage(systemSymbolName: NetMeter.symbol, accessibilityDescription: nil)!
                : NetMeter.barImage(icon: look == .both, up: rates.up, down: rates.down)
            let pad: CGFloat = 8, h = NSStatusBar.system.thickness
            let out = NSImage(size: NSSize(width: image.size.width + pad * 2, height: h), flipped: false) { rect in
                (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill(); rect.fill()
                let tinted = NSImage(size: image.size, flipped: false) { r in
                    image.draw(in: r)
                    (dark ? NSColor.white : NSColor.black).set(); r.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(x: pad, y: ((h - image.size.height) / 2).rounded(), width: image.size.width, height: image.size.height))
                return true
            }
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(out.size.width * 2), pixelsHigh: Int(h * 2), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = out.size   // 2x, like a Retina menu bar
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            out.draw(in: NSRect(origin: .zero, size: out.size))
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            NSApp.terminate(nil)
        }
    }
}
