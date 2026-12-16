import AppKit

// MARK: - small views

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class RowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 8, yRadius: 8).fill()
    }
    override var isEmphasized: Bool { get { false } set {} }
}

/// The 28pt square at the start of a row: glyph, colour swatch, image thumbnail or file icon.
final class Tile: NSView {
    enum Content { case symbol(String), swatch(NSColor), photo(NSImage), icon(NSImage) }
    private let glyph = NSImageView()
    var content: Content = .symbol("text.alignleft") {
        didSet {
            if case .symbol(let name) = content {
                glyph.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
                glyph.isHidden = false
            } else { glyph.isHidden = true }
            needsDisplay = true
        }
    }

    init() {
        super.init(frame: .zero)
        glyph.symbolConfiguration = .init(pointSize: 12.5, weight: .medium)
        glyph.contentTintColor = .secondaryLabelColor
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glyph)
        NSLayoutConstraint.activate([glyph.centerXAnchor.constraint(equalTo: centerXAnchor), glyph.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        let hairline = NSColor.labelColor.withAlphaComponent(0.14)
        switch content {
        case .symbol:
            NSColor.labelColor.withAlphaComponent(0.07).setFill(); shape.fill()
        case .swatch(let c):
            c.setFill(); shape.fill(); hairline.setStroke(); shape.stroke()
        case .photo(let img):
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            let s = img.size, k = max(bounds.width / s.width, bounds.height / s.height)   // aspect fill
            img.draw(in: NSRect(x: bounds.midX - s.width * k / 2, y: bounds.midY - s.height * k / 2, width: s.width * k, height: s.height * k))
            NSGraphicsContext.restoreGraphicsState()
            hairline.setStroke(); shape.stroke()
        case .icon(let img):
            img.draw(in: bounds)
        }
    }
}

final class Swatch: NSView {
    var color = NSColor.clear
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        color.setFill(); shape.fill()
        NSColor.labelColor.withAlphaComponent(0.14).setStroke(); shape.stroke()
    }
}

/// Solid wash over the blur so text keeps its contrast whatever sits behind the panel.
final class Tint: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.withAlphaComponent(0.72).setFill()
        bounds.fill()
    }
}

final class Chip: NSButton {
    var on = false { didSet { contentTintColor = on ? .labelColor : .tertiaryLabelColor; needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        if on {
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
        super.draw(dirtyRect)
    }
}

final class ClipCell: NSTableCellView {
    let tile = Tile(), title = NSTextField(labelWithString: ""), key = NSTextField(labelWithString: "")
    init() {
        super.init(frame: .zero)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        key.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        key.textColor = .tertiaryLabelColor
        key.setContentHuggingPriority(.required, for: .horizontal)
        for v in [tile, title, key] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), tile.centerYAnchor.constraint(equalTo: centerYAnchor),
            tile.widthAnchor.constraint(equalToConstant: 28), tile.heightAnchor.constraint(equalToConstant: 28),
            title.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 10), title.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: key.leadingAnchor, constant: -8),
            key.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18), key.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - panel

final class PanelController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private enum Row { case header(String), clip(Clip) }
    private static let filters: [(Kind?, String, String)] = [
        (nil, "square.grid.2x2", "All"), (.text, "text.alignleft", "Text"), (.image, "photo", "Images"),
        (.link, "link", "Links"), (.color, "paintpalette", "Colours"), (.file, "doc", "Files"),
    ]

    private let store = Store.shared
    private let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 780, height: 480),
                                 styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
    private let search = NSTextField()
    private let table = NSTableView()
    private let preview = NSView()
    private let metaIcon = NSImageView(), meta = NSTextField(labelWithString: "")
    private let guide = NSStackView()      // in place of the list and preview while there is no history: what umo does, and the keys
    private let divider = NSBox()
    private var chips: [Chip] = []
    private var actions: [NSButton] = []
    private var rows: [Row] = []
    private var filter: Kind?
    private var monitor: Any?
    private var apps: [String: (String, NSImage)] = [:]

    var isVisible: Bool { panel.isVisible }

    override init() {
        super.init()
        build()
        store.onChange = { [weak self] in if self?.panel.isVisible == true { self?.reload() } }
    }

    // MARK: layout

    private func build() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        // Blur and wash sit behind the content as siblings, not parents: text then draws in plain
        // label colours instead of blending with whatever window is behind.
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 14; root.layer?.masksToBounds = true
        root.layer?.borderWidth = 1; root.layer?.borderColor = NSColor(white: 0.5, alpha: 0.28).cgColor
        panel.contentView = root
        let blur = NSVisualEffectView(frame: root.bounds)
        blur.material = .popover; blur.state = .active; blur.blendingMode = .behindWindow
        let mask = NSImage(size: NSSize(width: 29, height: 29), flipped: false) { rect in
            NSColor.black.setFill(); NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill(); return true
        }
        mask.capInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14); mask.resizingMode = .stretch
        blur.maskImage = mask
        let tint = Tint(frame: root.bounds)
        for v in [blur, tint] { v.autoresizingMask = [.width, .height]; root.addSubview(v) }

        // top: search + type filter
        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        glass.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        glass.contentTintColor = .tertiaryLabelColor
        search.isBordered = false; search.drawsBackground = false; search.focusRingType = .none
        search.font = .systemFont(ofSize: 17)
        search.placeholderString = "Search"
        search.delegate = self
        search.cell?.usesSingleLineMode = true
        search.cell?.wraps = false; search.cell?.isScrollable = true
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        chips = PanelController.filters.enumerated().map { i, f in
            let c = Chip(image: NSImage(systemSymbolName: f.1, accessibilityDescription: f.2)!, target: self, action: #selector(pickFilter(_:)))
            c.tag = i; c.isBordered = false; c.imagePosition = .imageOnly; c.refusesFirstResponder = true
            c.symbolConfiguration = .init(pointSize: 13, weight: .medium)
            c.setAccessibilityLabel(f.2)
            c.toolTip = f.2
            c.widthAnchor.constraint(equalToConstant: 32).isActive = true
            c.heightAnchor.constraint(equalToConstant: 26).isActive = true
            return c
        }
        let chipRow = NSStackView(views: chips); chipRow.spacing = 2
        let top = NSStackView(views: [glass, search, chipRow])
        top.spacing = 10
        top.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 14)

        // list
        let column = NSTableColumn(identifier: .init("c"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.intercellSpacing = .zero
        table.refusesFirstResponder = true
        table.dataSource = self; table.delegate = self
        table.target = self; table.doubleAction = #selector(pasteAction)
        let list = NSScrollView()
        list.documentView = table
        list.drawsBackground = false
        list.hasVerticalScroller = true; list.scrollerStyle = .overlay; list.autohidesScrollers = true
        list.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        list.automaticallyAdjustsContentInsets = false

        // footer: where it came from (left), what you can do (right)
        metaIcon.imageScaling = .scaleProportionallyUpOrDown
        meta.font = .systemFont(ofSize: 12); meta.textColor = .secondaryLabelColor
        meta.lineBreakMode = .byTruncatingTail
        meta.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actions = [button("Paste", "↵", #selector(pasteAction)), button("Plain", "⇧↵", #selector(pastePlainAction)),
                   button("Pin", "⌘P", #selector(pinAction)), button("Delete", "⌘⌫", #selector(deleteAction))]
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let footer = NSStackView(views: [metaIcon, meta, spacer] + actions)
        footer.spacing = 8
        footer.setCustomSpacing(16, after: actions[0]); footer.setCustomSpacing(16, after: actions[1]); footer.setCustomSpacing(16, after: actions[2])
        footer.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)

        divider.boxType = .separator
        let lines = [NSBox(), divider, NSBox()]
        lines.forEach { $0.boxType = .separator }
        guide.orientation = .vertical; guide.alignment = .centerX; guide.spacing = 18
        for v in [top, list, preview, footer, metaIcon, guide] + lines { v.translatesAutoresizingMaskIntoConstraints = false }
        for v in [top, list, preview, footer, guide] + lines { root.addSubview(v) }
        NSLayoutConstraint.activate([
            guide.centerXAnchor.constraint(equalTo: root.centerXAnchor), guide.centerYAnchor.constraint(equalTo: list.centerYAnchor),
            lines[0].heightAnchor.constraint(equalToConstant: 1), lines[2].heightAnchor.constraint(equalToConstant: 1),   // or the layout is free to grow a line instead of the list
            top.topAnchor.constraint(equalTo: root.topAnchor), top.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: root.trailingAnchor), top.heightAnchor.constraint(equalToConstant: 54),
            lines[0].topAnchor.constraint(equalTo: top.bottomAnchor), lines[0].leadingAnchor.constraint(equalTo: root.leadingAnchor),
            lines[0].trailingAnchor.constraint(equalTo: root.trailingAnchor),

            list.topAnchor.constraint(equalTo: lines[0].bottomAnchor), list.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            list.widthAnchor.constraint(equalToConstant: 320), list.bottomAnchor.constraint(equalTo: lines[2].topAnchor),
            lines[1].leadingAnchor.constraint(equalTo: list.trailingAnchor), lines[1].topAnchor.constraint(equalTo: list.topAnchor),
            lines[1].bottomAnchor.constraint(equalTo: list.bottomAnchor), lines[1].widthAnchor.constraint(equalToConstant: 1),
            preview.leadingAnchor.constraint(equalTo: lines[1].trailingAnchor), preview.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            preview.topAnchor.constraint(equalTo: list.topAnchor), preview.bottomAnchor.constraint(equalTo: list.bottomAnchor),

            lines[2].bottomAnchor.constraint(equalTo: footer.topAnchor), lines[2].leadingAnchor.constraint(equalTo: root.leadingAnchor),
            lines[2].trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor), footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor), footer.heightAnchor.constraint(equalToConstant: 40),
            metaIcon.widthAnchor.constraint(equalToConstant: 16), metaIcon.heightAnchor.constraint(equalToConstant: 16),
            root.widthAnchor.constraint(equalToConstant: 780), root.heightAnchor.constraint(equalToConstant: 480),   // content must not resize the window
        ])
        root.layoutSubtreeIfNeeded()   // the list needs a real size before the first scroll-to-row
    }

    private func button(_ title: String, _ keys: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: "", target: self, action: action)
        let s = NSMutableAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor])
        s.append(NSAttributedString(string: "  " + keys, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.tertiaryLabelColor]))
        b.attributedTitle = s
        b.isBordered = false; b.refusesFirstResponder = true
        b.setAccessibilityLabel(title)
        return b
    }

    // MARK: show / hide

    func toggle() { panel.isVisible ? hide() : show() }

    private func place() {
        let screen = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2 + screen.height * 0.06))
    }

    /// Test hook (`umo --shot out.png`): show without taking the keyboard, save a picture of the window, quit.
    func debugShot(to path: String, query: String, down: Int, kind: String?) {
        search.stringValue = query
        filter = kind.flatMap(Kind.init(rawValue:))
        reload(selecting: nil)
        for _ in 0..<down { move(1) }
        place()
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            // the window plus what is behind it, so the blur looks as it does in use; --window: the window alone (for docs)
            var r = self.panel.frame.insetBy(dx: -28, dy: -28)
            r.origin.y = (NSScreen.screens.first?.frame.height ?? 0) - r.maxY
            let alone = CommandLine.arguments.contains("--window")
            if let cg = alone ? CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(self.panel.windowNumber), [.bestResolution])
                              : CGWindowListCreateImage(r, .optionOnScreenOnly, kCGNullWindowID, [.bestResolution]) {
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            guard CommandLine.arguments.contains("--hold") else { NSApp.terminate(nil); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {   // --hold: stay open 4 s, then closed 6 s, so memory can be measured in both
                self.hide()
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { NSApp.terminate(nil) }
            }
        }
    }

    func show() {
        search.stringValue = ""
        filter = nil
        reload(selecting: nil)
        place()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(search)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.handle(e) == true ? nil : e }
        }
    }

    func hide() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        panel.orderOut(nil)
        preview.subviews.forEach { $0.removeFromSuperview() }   // a closed panel should not keep a decoded picture in memory,
        DispatchQueue.main.async { malloc_zone_pressure_relief(nil, 0) }   // nor the freed space behind it: hand that back to macOS
    }

    func windowDidResignKey(_ notification: Notification) { hide() }

    // MARK: data

    private func reload(selecting keep: String? = "") {
        let old = keep == "" ? selected?.id : keep
        let q = search.stringValue.trimmingCharacters(in: .whitespaces)
        let hits = store.clips.filter { c in
            (filter == nil || c.kind == filter) &&
                (q.isEmpty || c.text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || appInfo(c.app)?.0.range(of: q, options: .caseInsensitive) != nil
                    || c.kind.rawValue.hasPrefix(q.lowercased()))
        }
        rows = []
        let pinned = hits.filter(\.pinned)
        if !pinned.isEmpty { rows.append(.header("Pinned")); rows += pinned.map(Row.clip) }
        var day = ""
        for c in hits where !c.pinned {
            let d = PanelController.dayName(c.date)
            if d != day { day = d; rows.append(.header(d)) }
            rows.append(.clip(c))
        }
        for (i, chip) in chips.enumerated() { chip.on = PanelController.filters[i].0 == filter }
        search.placeholderString = filter == nil ? "Search" : "Search " + (PanelController.filters.first { $0.0 == filter }?.2.lowercased() ?? "")
        table.reloadData()
        let target = rows.firstIndex { if case .clip(let c) = $0 { return c.id == old }; return false }
            ?? rows.firstIndex { if case .clip = $0 { return true }; return false }
        if let target {
            table.selectRowIndexes([target], byExtendingSelection: false)
            table.scrollRowToVisible(target == 1 ? 0 : target)
        }
        showSelection()
    }

    private static func dayName(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        let f = DateFormatter(); f.dateFormat = "EEE d MMM"
        return f.string(from: d)
    }

    private var selected: Clip? {
        guard rows.indices.contains(table.selectedRow), case .clip(let c) = rows[table.selectedRow] else { return nil }
        return c
    }

    private func appInfo(_ bundle: String?) -> (String, NSImage)? {
        guard let bundle else { return nil }
        if let hit = apps[bundle] { return hit }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let info = (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), NSWorkspace.shared.icon(forFile: url.path))
        apps[bundle] = info
        return info
    }

    // MARK: table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return row == 0 ? 26 : 34 }
        return 40
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .clip = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { RowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let name):
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: name)
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .tertiaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 20),
                                         label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -5)])
            return cell
        case .clip(let clip):
            let cell = tableView.makeView(withIdentifier: .init("clip"), owner: nil) as? ClipCell ?? ClipCell()
            cell.identifier = .init("clip")
            cell.title.stringValue = clip.title
            cell.title.font = clip.isCode || clip.kind == .color ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
            cell.title.textColor = clip.kind == .image ? .secondaryLabelColor : .labelColor
            switch clip.kind {
            case .text: cell.tile.content = .symbol(clip.isCode ? "curlybraces" : "text.alignleft")
            case .link: cell.tile.content = .symbol("link")
            case .color: cell.tile.content = .swatch(parseColor(clip.text) ?? .clear)
            case .image: cell.tile.content = store.thumb(clip).map { .photo($0) } ?? .symbol("photo")
            case .file: cell.tile.content = .icon(NSWorkspace.shared.icon(forFile: String(clip.text.split(separator: "\n").first ?? "")))
            }
            let n = rows[...row].reduce(0) { if case .clip = $1 { return $0 + 1 }; return $0 }
            cell.key.stringValue = n <= 9 ? "⌘\(n)" : ""
            return cell
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) { showSelection() }

    // MARK: preview

    private func showSelection() {
        preview.subviews.forEach { $0.removeFromSuperview() }
        let clip = selected
        for b in actions { b.isHidden = clip == nil }
        let fresh = store.clips.isEmpty
        guide.isHidden = !fresh; divider.isHidden = fresh
        guard let clip else {
            metaIcon.image = nil; meta.stringValue = ""
            if fresh { fillGuide(); return }
            let empty = NSTextField(labelWithString: "No matches")
            empty.font = .systemFont(ofSize: 13); empty.textColor = .tertiaryLabelColor
            empty.translatesAutoresizingMaskIntoConstraints = false
            preview.addSubview(empty)
            NSLayoutConstraint.activate([empty.centerXAnchor.constraint(equalTo: preview.centerXAnchor), empty.centerYAnchor.constraint(equalTo: preview.centerYAnchor)])
            return
        }
        (actions[2].attributedTitle.mutableCopy() as? NSMutableAttributedString).map {
            $0.replaceCharacters(in: NSRange(location: 0, length: ($0.string as NSString).range(of: "  ").location), with: clip.pinned ? "Unpin" : "Pin")
            actions[2].attributedTitle = $0
        }
        actions[1].isHidden = clip.kind == .image || clip.kind == .file

        let body: NSView
        switch clip.kind {
        case .image: body = imageView(store.preview(clip))
        case .color: body = colorView(clip)
        case .file: body = fileView(clip)
        default: body = textView(clip)
        }
        body.translatesAutoresizingMaskIntoConstraints = false
        preview.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 20), body.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -20),
            body.topAnchor.constraint(equalTo: preview.topAnchor, constant: 18), body.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -18),
        ])

        let info = appInfo(clip.app)
        metaIcon.image = info?.1
        metaIcon.isHidden = info == nil
        let rel = RelativeDateTimeFormatter(); rel.unitsStyle = .abbreviated
        var parts = [info?.0, abs(clip.date.timeIntervalSinceNow) < 60 ? "now" : rel.localizedString(for: clip.date, relativeTo: Date())].compactMap { $0 }
        switch clip.kind {
        case .image: parts += ["\(clip.w) × \(clip.h)", ByteCountFormatter.string(fromByteCount: Int64(clip.bytes), countStyle: .file)]
        case .text:
            let lines = clip.text.split(whereSeparator: \.isNewline).count
            parts.append(lines > 1 ? "\(lines) lines" : "\(clip.text.count) characters")
        default: break
        }
        meta.stringValue = parts.joined(separator: "  ·  ")
    }

    /// The first thing a new user sees: what umo does and which keys do it.
    private func fillGuide() {
        guide.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let title = NSTextField(labelWithString: "Nothing copied yet")
        title.font = .systemFont(ofSize: 15, weight: .medium); title.textColor = .secondaryLabelColor
        let keys = NSGridView(numberOfColumns: 2, rows: 0)
        keys.rowSpacing = 9; keys.columnSpacing = 14
        let does: [(Slot, String)] = [(.clipboard, "Open this clipboard"), (.english, "Copy text from the screen"),
                                      (.bangla, "Copy Bangla text from the screen"), (.dictate, "Dictate")]
        for (slot, what) in does {
            guard let shortcut = Prefs.shortcut(slot) else { continue }
            let key = NSTextField(labelWithString: shortcut.label)
            key.font = .systemFont(ofSize: 13, weight: .medium); key.textColor = .tertiaryLabelColor
            let name = NSTextField(labelWithString: what)
            name.font = .systemFont(ofSize: 13)
            keys.addRow(with: [key, name])
        }
        keys.column(at: 0).xPlacement = .trailing
        for v in [title, keys] as [NSView] { guide.addArrangedSubview(v) }
    }

    private func textView(_ clip: Clip) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false; tv.isSelectable = false; tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.font = clip.isCode ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: clip.kind == .link ? 15 : 13.5)
        tv.textColor = .labelColor
        let style = NSMutableParagraphStyle(); style.lineSpacing = 3
        if clip.kind == .link { style.lineBreakMode = .byCharWrapping }
        tv.defaultParagraphStyle = style
        tv.string = clip.text
        return scroll
    }

    private func imageView(_ image: NSImage?) -> NSView {
        let v = NSImageView()
        v.image = image
        v.imageScaling = .scaleProportionallyDown
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            v.setContentCompressionResistancePriority(.init(1), for: axis); v.setContentHuggingPriority(.init(1), for: axis)
        }
        return v
    }

    private func colorView(_ clip: Clip) -> NSView {
        let color = parseColor(clip.text) ?? .clear
        let swatch = Swatch(); swatch.color = color
        swatch.setContentHuggingPriority(.init(1), for: .vertical)
        let rows = colorFormats(color).enumerated().map { i, f -> NSView in
            let name = NSTextField(labelWithString: f.0)
            name.font = .systemFont(ofSize: 11, weight: .semibold); name.textColor = .tertiaryLabelColor
            name.widthAnchor.constraint(equalToConstant: 34).isActive = true
            let value = NSButton(title: f.1, target: self, action: #selector(pasteFormat(_:)))
            value.isBordered = false; value.refusesFirstResponder = true
            value.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
            value.contentTintColor = .labelColor
            value.tag = i
            let row = NSStackView(views: [name, value]); row.spacing = 8
            return row
        }
        let stack = NSStackView(views: [swatch] + rows)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        stack.setCustomSpacing(18, after: swatch)
        swatch.translatesAutoresizingMaskIntoConstraints = false
        swatch.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func fileView(_ clip: Clip) -> NSView {
        let paths = clip.text.split(separator: "\n").map(String.init)
        if paths.count == 1, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: paths[0]) as CFURL, nil), CGImageSourceGetCount(src) > 0,
           let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                 kCGImageSourceThumbnailMaxPixelSize: 1600] as [CFString: Any] as CFDictionary) {
            return imageView(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))   // image file: show the picture
        }
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        for p in paths.prefix(7) {
            let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: p))
            icon.widthAnchor.constraint(equalToConstant: 36).isActive = true; icon.heightAnchor.constraint(equalToConstant: 36).isActive = true
            let name = NSTextField(labelWithString: (p as NSString).lastPathComponent)
            name.font = .systemFont(ofSize: 13.5, weight: .medium); name.lineBreakMode = .byTruncatingMiddle
            let folder = NSTextField(labelWithString: ((p as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
            folder.font = .systemFont(ofSize: 11.5); folder.textColor = .secondaryLabelColor; folder.lineBreakMode = .byTruncatingHead
            for l in [name, folder] { l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
            let text = NSStackView(views: [name, folder]); text.orientation = .vertical; text.alignment = .leading; text.spacing = 2
            let row = NSStackView(views: [icon, text]); row.spacing = 12
            stack.addArrangedSubview(row)
        }
        if paths.count > 7 {
            let more = NSTextField(labelWithString: "+\(paths.count - 7)"); more.textColor = .tertiaryLabelColor
            stack.addArrangedSubview(more)
        }
        let wrap = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: wrap.topAnchor), stack.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
                                     stack.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor)])
        return wrap
    }

    // MARK: actions

    @objc private func pasteAction() { paste(plain: false) }
    @objc private func pastePlainAction() { paste(plain: true) }

    private func paste(plain: Bool, override: String? = nil) {
        guard let clip = selected else { return }
        store.copy(clip, plain: plain, override: override)
        hide()
        Paster.paste()
    }

    @objc private func pasteFormat(_ sender: NSButton) {
        guard let clip = selected, let c = parseColor(clip.text) else { return }
        paste(plain: true, override: colorFormats(c)[sender.tag].1)
    }

    @objc private func pinAction() {
        guard let clip = selected else { return }
        store.togglePin(clip.id)
        reload(selecting: clip.id)
    }

    @objc private func deleteAction() {
        guard let clip = selected else { return }
        let clipRows = rows.compactMap { r -> String? in if case .clip(let c) = r { return c.id }; return nil }
        let i = clipRows.firstIndex(of: clip.id) ?? 0
        let next = i + 1 < clipRows.count ? clipRows[i + 1] : (i > 0 ? clipRows[i - 1] : nil)
        store.delete(clip.id)
        reload(selecting: next)
    }

    @objc private func pickFilter(_ sender: NSButton) {
        filter = PanelController.filters[sender.tag].0
        reload(selecting: nil)
    }

    func controlTextDidChange(_ obj: Notification) { reload(selecting: nil) }

    private func move(_ step: Int) {
        var i = table.selectedRow + step
        while rows.indices.contains(i) {
            if case .clip = rows[i] {
                table.selectRowIndexes([i], byExtendingSelection: false)
                table.scrollRowToVisible(i == 1 ? 0 : i)   // keep the first header in view
                return
            }
            i += step
        }
    }

    /// All keyboard control lives here. Returns true when the key was used.
    private func handle(_ e: NSEvent) -> Bool {
        guard panel.isKeyWindow else { return false }
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        switch e.keyCode {
        case 125: move(1); return true                                   // ↓
        case 126: move(-1); return true                                  // ↑
        case 36, 76: paste(plain: mods == .shift); return true           // ↵
        case 53:                                                         // esc: clear search first, then close
            if search.stringValue.isEmpty && filter == nil { hide() } else { search.stringValue = ""; filter = nil; reload(selecting: nil) }
            return true
        case 48:                                                         // tab: next / previous type
            let i = PanelController.filters.firstIndex { $0.0 == filter } ?? 0, n = PanelController.filters.count
            filter = PanelController.filters[(i + (mods == .shift ? n - 1 : 1)) % n].0
            reload(selecting: nil)
            return true
        case 51 where mods == .command: deleteAction(); return true      // ⌘⌫
        default: break
        }
        guard mods == .command, let ch = e.charactersIgnoringModifiers else { return false }
        if ch == "p" { pinAction(); return true }
        if let n = Int(ch), n >= 1 {                                      // ⌘1…⌘9: paste the nth item
            let clipRows = rows.indices.filter { if case .clip = rows[$0] { return true }; return false }
            guard n <= clipRows.count else { return true }
            table.selectRowIndexes([clipRows[n - 1]], byExtendingSelection: false)
            paste(plain: false)
            return true
        }
        return false
    }
}
