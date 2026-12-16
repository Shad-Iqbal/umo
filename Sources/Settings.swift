import AppKit
import Carbon.HIToolbox

/// The things a shortcut can start.
enum Slot: String, CaseIterable {
    case clipboard, english, bangla, storage, privacy
    var name: String {
        switch self {
        case .clipboard: return "Clipboard"
        case .english: return "English OCR"
        case .bangla: return "Bangla OCR"
        case .storage: return "Storage"
        case .privacy: return "Privacy & Security"
        }
    }

    /// The System Settings page this slot opens, if it is that kind of slot.
    var pane: URL? {
        switch self {
        case .storage: return URL(string: "x-apple.systempreferences:com.apple.settings.Storage")
        case .privacy: return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
        default: return nil
        }
    }
}

struct Shortcut: Codable, Equatable {
    var key: UInt32      // virtual key code
    var mods: UInt32     // Carbon modifier bits
    var label: String    // "⌃⇧W"
    var ch: String       // unshifted character, for the menu hint ("" for special keys)

    var flags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if mods & UInt32(controlKey) != 0 { f.insert(.control) }
        if mods & UInt32(optionKey) != 0 { f.insert(.option) }
        if mods & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if mods & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }
}

extension Shortcut {
    /// The shortcut a key press describes, or nil when it has no ⌘, ⌃ or ⌥ or no nameable key.
    init?(event e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .control, .option, .shift])
        guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
        var mods = 0, label = ""
        for (flag, carbon, sign) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
        where flags.contains(flag) { mods |= carbon; label += sign }
        let special: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3",
                                         118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        let ch = special[e.keyCode] == nil ? (e.characters(byApplyingModifiers: []) ?? "") : ""
        guard let name = special[e.keyCode] ?? (ch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ch.uppercased()) else { return nil }
        self.init(key: UInt32(e.keyCode), mods: UInt32(mods), label: label + name, ch: ch)
    }
}

// MARK: - stored settings

/// Shortcuts, engines and models live in UserDefaults; API keys live in a private file (see Secrets).
enum Prefs {
    private static let d = UserDefaults.standard
    private static let cs = UInt32(controlKey | shiftKey)
    private static let defaultShortcuts: [Slot: Shortcut] = [
        .clipboard: Shortcut(key: UInt32(kVK_ANSI_W), mods: cs, label: "⌃⇧W", ch: "w"),
        .english: Shortcut(key: UInt32(kVK_ANSI_E), mods: cs, label: "⌃⇧E", ch: "e"),
        .bangla: Shortcut(key: UInt32(kVK_ANSI_R), mods: cs, label: "⌃⇧R", ch: "r"),
        .storage: Shortcut(key: UInt32(kVK_ANSI_U), mods: cs, label: "⌃⇧U", ch: "u"),
        .privacy: Shortcut(key: UInt32(kVK_ANSI_Y), mods: cs, label: "⌃⇧Y", ch: "y"),
    ]
    private static let defaultModels: [Engine: String] = [.gemini: "gemini-3.1-flash-lite, gemini-3.5-flash-lite", .llama: "agentic, cost_effective"]

    static func shortcut(_ slot: Slot) -> Shortcut? {
        guard let data = d.data(forKey: "shortcut.\(slot.rawValue)") else { return defaultShortcuts[slot] }
        return try? JSONDecoder().decode(Shortcut.self, from: data)   // empty data = cleared on purpose
    }

    static func setShortcut(_ slot: Slot, _ s: Shortcut?) {
        d.set(s.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "shortcut.\(slot.rawValue)")
    }

    static func engine(_ slot: Slot) -> Engine {
        let saved = Engine(rawValue: d.string(forKey: "engine.\(slot.rawValue)") ?? "")
        if slot == .bangla { return saved == .gemini ? .gemini : .llama }   // the on-device engine has no Bangla
        return saved ?? .apple
    }

    static func setEngine(_ slot: Slot, _ e: Engine) { d.set(e.rawValue, forKey: "engine.\(slot.rawValue)") }

    static func modelText(_ e: Engine) -> String { d.string(forKey: "models.\(e.rawValue)") ?? defaultModels[e] ?? "" }
    static func setModelText(_ e: Engine, _ s: String) {
        if split(s).isEmpty { d.removeObject(forKey: "models.\(e.rawValue)") } else { d.set(s, forKey: "models.\(e.rawValue)") }
    }
    static func models(_ e: Engine) -> [String] { split(modelText(e)) }

    static func keyText(_ e: Engine) -> String { Secrets.get(e.rawValue) }
    static func setKeyText(_ e: Engine, _ s: String) { Secrets.set(e.rawValue, split(s).joined(separator: ", ")) }
    static func keys(_ e: Engine) -> [String] { split(keyText(e)) }

    private static func split(_ s: String) -> [String] {
        s.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// API keys sit in one file that only this user account can read.
/// Not the Keychain: for a self-signed app macOS asks for the login password again after every rebuild.
enum Secrets {
    private static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("umo")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("keys.json")
    }()

    private static func all() -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) ?? [:]
    }

    static func get(_ name: String) -> String { all()[name] ?? "" }

    static func set(_ name: String, _ value: String) {
        var a = all()
        a[name] = value.isEmpty ? nil : value
        guard let d = try? JSONEncoder().encode(a) else { return }
        FileManager.default.createFile(atPath: file.path, contents: d, attributes: [.posixPermissions: 0o600])
    }
}

// MARK: - permissions

enum Permissions {
    static var screen: Bool { CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// macOS only shows its own prompt once, so always open the right Settings page and say what to do.
    static func askScreen() {
        CGRequestScreenCaptureAccess()
        open("Privacy_ScreenCapture")
        Toast.show("Turn on umo under Screen Recording, then reopen it", symbol: "exclamationmark.triangle.fill", seconds: 6)
    }

    static func askAccessibility() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        open("Privacy_Accessibility")
    }

    private static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

// MARK: - global hotkeys

enum HotKeys {
    private static var refs: [EventHotKeyRef] = []
    private static var installed = false
    static var action: (Slot) -> Void = { _ in }

    /// Registers whatever is in Prefs. Call again after any change.
    static func register() {
        unregister()
        if !installed {
            installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                let n = Int(id.id)
                DispatchQueue.main.async { if Slot.allCases.indices.contains(n) { HotKeys.action(Slot.allCases[n]) } }
                return noErr
            }, 1, &spec, nil, nil)
        }
        for (i, slot) in Slot.allCases.enumerated() {
            guard let s = Prefs.shortcut(slot) else { continue }
            var ref: EventHotKeyRef?
            let err = RegisterEventHotKey(s.key, s.mods, EventHotKeyID(signature: 0x756D_6F20, id: UInt32(i)), GetApplicationEventTarget(), 0, &ref)
            if err == noErr, let ref { refs.append(ref) } else { NSLog("umo: shortcut for \(slot.rawValue) not registered (\(err))") }
        }
    }

    static func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
    }
}

// MARK: - shortcut recorder

/// Click, then press the new shortcut. Esc cancels, ⌫ clears.
final class ShortcutField: NSButton {
    var shortcut: Shortcut? { didSet { show() } }
    var accept: ((Shortcut?) -> Bool)?   // return false to refuse (already used elsewhere)
    private var monitor: Any?

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self; action = #selector(toggle)
        widthAnchor.constraint(equalToConstant: 150).isActive = true
        show()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show() { title = monitor != nil ? "Type shortcut" : (shortcut?.label ?? "None") }

    @objc private func toggle() { monitor == nil ? start() : stop() }

    private func start() {
        HotKeys.unregister()   // so pressing a current shortcut records it instead of firing it
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.record(e); return nil }
        show()
    }

    func stop() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m); monitor = nil
        HotKeys.register()
        show()
    }

    private func record(_ e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if e.keyCode == 53 { stop(); return }                                        // esc
        if e.keyCode == 51 && flags.isEmpty { commit(nil); return }                  // ⌫
        guard let s = Shortcut(event: e) else { NSSound.beep(); return }
        commit(s)
    }

    private func commit(_ s: Shortcut?) {
        if accept?(s) ?? true { shortcut = s } else { NSSound.beep() }
        stop()
    }
}

// MARK: - settings window

final class SettingsController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let grid = NSGridView(numberOfColumns: 3, rows: 0)
    private var recorders: [Slot: ShortcutField] = [:]
    private var keyFields: [Engine: NSSecureTextField] = [:], modelFields: [Engine: NSTextField] = [:]
    private var notes: [Engine: NSTextField] = [:], testButtons: [Engine: NSButton] = [:]
    private var granted: [NSTextField] = [], grantButtons: [NSButton] = []
    private static let cloud: [Engine] = [.llama, .gemini]

    override init() {
        super.init()
        window.title = "umo Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
    }

    private func build() {
        grid.rowSpacing = 10; grid.columnSpacing = 12
        func label(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }
        func header(_ s: String) {
            let l = label(s); l.font = .systemFont(ofSize: 13, weight: .semibold)
            let row = grid.addRow(with: [l])
            row.mergeCells(in: NSRange(location: 0, length: 3))
            row.cell(at: 0).xPlacement = .leading
            if grid.numberOfRows > 1 { row.topPadding = 16 }
        }

        header("Shortcuts")
        for slot in Slot.allCases {
            let field = ShortcutField()
            field.shortcut = Prefs.shortcut(slot)
            field.accept = { [weak self] s in self?.setShortcut(slot, s) ?? false }
            recorders[slot] = field
            let controls = NSStackView(views: [field])
            controls.spacing = 10
            if slot == .english || slot == .bangla {   // which engine reads the text
                let engines: [Engine] = slot == .bangla ? SettingsController.cloud : Engine.allCases
                let pop = NSPopUpButton()
                pop.addItems(withTitles: engines.map(\.name))
                pop.selectItem(at: engines.firstIndex(of: Prefs.engine(slot)) ?? 0)
                pop.tag = Slot.allCases.firstIndex(of: slot)!
                pop.target = self; pop.action = #selector(pickEngine(_:))
                pop.setAccessibilityLabel("\(slot.name) engine")
                controls.addArrangedSubview(pop)
            }
            grid.addRow(with: [label(slot.name), controls]).mergeCells(in: NSRange(location: 1, length: 2))
        }

        for engine in SettingsController.cloud {
            header(engine.name)
            let keys = NSSecureTextField(string: Prefs.keyText(engine))
            keys.placeholderString = "key, key"
            let models = NSTextField(string: Prefs.modelText(engine))
            for f in [keys, models] { f.delegate = self; f.widthAnchor.constraint(equalToConstant: 320).isActive = true }
            let test = NSButton(title: "Test", target: self, action: #selector(test(_:)))
            test.bezelStyle = .rounded
            test.tag = Engine.allCases.firstIndex(of: engine)!
            grid.addRow(with: [label("API keys"), keys, test])
            grid.addRow(with: [label(engine == .gemini ? "Models" : "Tier"), models])
            let note = NSTextField(wrappingLabelWithString: "")
            note.font = .systemFont(ofSize: 12)
            note.preferredMaxLayoutWidth = 400
            let row = grid.addRow(with: [NSGridCell.emptyContentView, note])
            row.mergeCells(in: NSRange(location: 1, length: 2))
            row.isHidden = true
            keyFields[engine] = keys; modelFields[engine] = models; notes[engine] = note; testButtons[engine] = test
        }

        header("Permissions")
        for (i, name) in ["Accessibility", "Screen Recording"].enumerated() {
            let ok = label("Allowed"); ok.textColor = .secondaryLabelColor
            let ask = NSButton(title: "Allow…", target: self, action: #selector(allow(_:)))
            ask.bezelStyle = .rounded; ask.tag = i
            let cell = NSStackView(views: [ok, ask])
            granted.append(ok); grantButtons.append(ask)
            grid.addRow(with: [label(name), cell])
        }
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline

        let content = NSView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 22), grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28), grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
        ])
        window.contentView = content
        refreshPermissions()
    }

    private func refreshPermissions() {
        for (i, ok) in [Permissions.accessibility, Permissions.screen].enumerated() {
            granted[i].isHidden = !ok
            grantButtons[i].isHidden = ok
        }
    }

    func show() {
        refreshPermissions()
        window.layoutIfNeeded()
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Test hook (`umo --shot out.png --settings [--test]`): picture of this window without taking focus.
    func debugShot(to path: String, runTests: Bool) {
        refreshPermissions()
        window.layoutIfNeeded()
        window.center()
        window.orderFrontRegardless()
        if runTests { SettingsController.cloud.forEach { test(testButtons[$0]!) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + (runTests ? 9 : 0.8)) {
            if let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(self.window.windowNumber), [.bestResolution]) {
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: changes

    private func setShortcut(_ slot: Slot, _ s: Shortcut?) -> Bool {
        if let s, Slot.allCases.contains(where: { $0 != slot && Prefs.shortcut($0)?.key == s.key && Prefs.shortcut($0)?.mods == s.mods }) { return false }
        Prefs.setShortcut(slot, s)   // the recorder re-registers the hotkeys when it stops
        return true
    }

    @objc private func pickEngine(_ sender: NSPopUpButton) {
        let slot = Slot.allCases[sender.tag]
        Prefs.setEngine(slot, (slot == .bangla ? SettingsController.cloud : Engine.allCases)[sender.indexOfSelectedItem])
    }

    private func save() {
        for engine in SettingsController.cloud {
            if let f = keyFields[engine], f.stringValue != Prefs.keyText(engine) { Prefs.setKeyText(engine, f.stringValue) }
            if let f = modelFields[engine] {
                Prefs.setModelText(engine, f.stringValue)
                f.stringValue = Prefs.modelText(engine)   // an emptied field falls back to the default
            }
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) { save() }

    func windowDidBecomeKey(_ notification: Notification) { refreshPermissions() }

    func windowDidResignKey(_ notification: Notification) { recorders.values.forEach { $0.stop() } }

    func windowWillClose(_ notification: Notification) {
        window.makeFirstResponder(nil)   // commit a field still being edited
        save()
        recorders.values.forEach { $0.stop() }
    }

    @objc private func allow(_ sender: NSButton) {
        sender.tag == 0 ? Permissions.askAccessibility() : Permissions.askScreen()
    }

    /// Reads a small generated picture with the saved keys and models, and says what came back.
    @objc private func test(_ sender: NSButton) {
        window.makeFirstResponder(nil)
        save()
        let engine = Engine.allCases[sender.tag]
        let picture = NSImage(size: NSSize(width: 420, height: 120), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("umo 2026" as NSString).draw(at: NSPoint(x: 40, y: 30), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 48), .foregroundColor: NSColor.black])
            return true
        }
        guard let png = picture.png else { return }
        note(engine, "Testing…", .secondaryLabelColor)
        sender.isEnabled = false
        DispatchQueue.global().async {
            let start = Date()
            let result = Result { try OCR.read(png, engine) }
            let took = String(format: "%.1f s", Date().timeIntervalSince(start))
            DispatchQueue.main.async {
                sender.isEnabled = true
                switch result {
                case .success(let text) where text.lowercased().contains("umo"): self.note(engine, "Works · \(took)", .systemGreen)
                case .success(let text): self.note(engine, "Answered, but read “\(text.prefix(60))”", .systemOrange)
                case .failure(let e): self.note(engine, e.localizedDescription, .systemRed)
                }
            }
        }
    }

    private func note(_ engine: Engine, _ text: String, _ color: NSColor) {
        guard let label = notes[engine] else { return }
        label.stringValue = text
        label.textColor = color
        grid.cell(for: label)?.row?.isHidden = text.isEmpty
        window.layoutIfNeeded()
    }
}
