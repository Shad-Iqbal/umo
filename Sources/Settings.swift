import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement

/// The things a shortcut can start.
enum Slot: String, CaseIterable {
    case clipboard, english, bangla, dictate, storage, privacy
    var name: String {
        switch self {
        case .clipboard: return "Clipboard"
        case .english: return "English OCR"
        case .bangla: return "Bangla OCR"
        case .dictate: return "Dictation"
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

    /// The engines this slot can use, first one the default. Empty when it uses none.
    var engines: [Engine] {
        switch self {
        case .english: return Engine.ocr
        case .bangla: return [.llama, .gemini]   // the on-device engine has no Bangla
        case .dictate: return [.gemini, .scribe, .groq]
        default: return []
        }
    }
}

/// What umo's menu bar item shows.
enum BarLook: String, CaseIterable {
    case speed, icon, both
    var name: String { ["speed": "Network speed", "icon": "Icon", "both": "Icon and speed"][rawValue]! }
}

struct Shortcut: Codable, Equatable {
    var key: UInt32      // virtual key code
    var mods: UInt32     // Carbon modifier bits
    var label: String    // "⌃⇧W"
    var ch: String       // unshifted character, for the menu hint ("" for special keys)

    /// The key as a menu shows it. Arrows, Space, ↩, ⇥ and F-keys have no typed character, so they come from the key code.
    var menuKey: String {
        if !ch.isEmpty { return ch }
        let special: [UInt32: Int] = [123: NSLeftArrowFunctionKey, 124: NSRightArrowFunctionKey, 125: NSDownArrowFunctionKey, 126: NSUpArrowFunctionKey,
                                      49: 0x20, 36: 0x0D, 48: 0x09, 122: NSF1FunctionKey, 120: NSF2FunctionKey, 99: NSF3FunctionKey, 118: NSF4FunctionKey,
                                      96: NSF5FunctionKey, 97: NSF6FunctionKey, 98: NSF7FunctionKey, 100: NSF8FunctionKey, 101: NSF9FunctionKey,
                                      109: NSF10FunctionKey, 103: NSF11FunctionKey, 111: NSF12FunctionKey]
        return special[key].flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? ""
    }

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
        .dictate: Shortcut(key: UInt32(kVK_ANSI_D), mods: cs, label: "⌃⇧D", ch: "d"),
        .storage: Shortcut(key: UInt32(kVK_ANSI_U), mods: cs, label: "⌃⇧U", ch: "u"),
        .privacy: Shortcut(key: UInt32(kVK_ANSI_Y), mods: cs, label: "⌃⇧Y", ch: "y"),
    ]
    private static let defaultModels: [Engine: String] = [.gemini: "gemini-3.1-flash-lite, gemini-3.5-flash-lite", .llama: "agentic, cost_effective", .groq: "whisper-large-v3", .scribe: "scribe_v3, scribe_v2"]

    static func shortcut(_ slot: Slot) -> Shortcut? {
        guard let data = d.data(forKey: "shortcut.\(slot.rawValue)") else { return defaultShortcuts[slot] }
        return try? JSONDecoder().decode(Shortcut.self, from: data)   // empty data = cleared on purpose
    }

    static func setShortcut(_ slot: Slot, _ s: Shortcut?) {
        d.set(s.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "shortcut.\(slot.rawValue)")
    }

    static func engine(_ slot: Slot) -> Engine {
        let saved = Engine(rawValue: d.string(forKey: "engine.\(slot.rawValue)") ?? "")
        return saved.flatMap { slot.engines.contains($0) ? $0 : nil } ?? slot.engines.first ?? .apple
    }

    static func setEngine(_ slot: Slot, _ e: Engine) { d.set(e.rawValue, forKey: "engine.\(slot.rawValue)") }

    /// The languages dictated in, as codes ("en", "bn"). Empty: the speech service decides.
    static var languages: [String] {
        get { split(d.string(forKey: "dictation.languages") ?? "").map { $0.lowercased() }.filter { (2...3).contains($0.count) } }
        set { d.set(newValue.joined(separator: ", "), forKey: "dictation.languages") }
    }

    static var barLook: BarLook {
        get { BarLook(rawValue: d.string(forKey: "barLook") ?? "") ?? .speed }
        set { d.set(newValue.rawValue, forKey: "barLook") }
    }

    static func defaultModelText(_ e: Engine) -> String { defaultModels[e] ?? "" }
    static func modelText(_ e: Engine) -> String { d.string(forKey: "models.\(e.rawValue)") ?? defaultModels[e] ?? "" }
    static func setModelText(_ e: Engine, _ s: String) {
        // an emptied or untouched field keeps following the default, so a better default reaches everyone
        if split(s).isEmpty || s == defaultModels[e] { d.removeObject(forKey: "models.\(e.rawValue)") } else { d.set(s, forKey: "models.\(e.rawValue)") }
    }
    static func models(_ e: Engine) -> [String] { split(modelText(e)) }

    static func keyText(_ e: Engine) -> String { Secrets.get(e.rawValue) }
    static func setKeyText(_ e: Engine, _ s: String) { Secrets.set(e.rawValue, split(s).joined(separator: ", ")) }
    static func keys(_ e: Engine) -> [String] { split(keyText(e)) }

    /// The action that already uses these keys, other than `slot`.
    static func owner(of s: Shortcut, except slot: Slot) -> Slot? {
        Slot.allCases.first { $0 != slot && shortcut($0)?.key == s.key && shortcut($0)?.mods == s.mods }
    }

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
    static var pretend = false   // test hook: draw Settings as it looks once everything is allowed
    static var screen: Bool { pretend || CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { pretend || AXIsProcessTrusted() }
    static var microphone: Bool { pretend || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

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

    static func askMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { _ in }; return }
        open("Privacy_Microphone")
        Toast.show("Turn on umo under Microphone", symbol: "exclamationmark.triangle.fill", seconds: 6)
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
    static var released: (Slot) -> Void = { _ in }

    /// Registers whatever is in Prefs. Call again after any change.
    static func register() {
        unregister()
        if !installed {
            installed = true
            var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                         EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                let n = Int(id.id), down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                DispatchQueue.main.async {
                    if n == HotKeys.escapeID { if down { HotKeys.onEscape() }; return }
                    guard Slot.allCases.indices.contains(n) else { return }
                    down ? HotKeys.action(Slot.allCases[n]) : HotKeys.released(Slot.allCases[n])
                }
                return noErr
            }, 2, &specs, nil, nil)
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

    fileprivate static let escapeID = 999
    private static var escape: EventHotKeyRef?
    static var onEscape: () -> Void = {}

    /// While on, Esc goes to `onEscape` instead of the app in front. Keep it on only as long as needed.
    static func catchEscape(_ on: Bool) {
        if on, escape == nil {
            RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x756D_6F20, id: UInt32(escapeID)), GetApplicationEventTarget(), 0, &escape)
        } else if !on, let e = escape {
            UnregisterEventHotKey(e); escape = nil
        }
    }
}

// MARK: - shortcut recorder

/// Click, then press the new shortcut. Esc cancels, ⌫ clears.
final class ShortcutField: NSButton {
    var shortcut: Shortcut? { didSet { show() } }
    var accept: ((Shortcut?) -> String?)?   // returns the action that already has these keys, or nil when saved
    private var monitor: Any?

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self; action = #selector(toggle)
        widthAnchor.constraint(equalToConstant: 150).isActive = true
        cell?.lineBreakMode = .byTruncatingMiddle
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
        let taken = accept?(s) ?? nil
        if taken == nil { shortcut = s }
        stop()
        if let taken {   // say why it was refused, then show the old shortcut again
            title = "Used by \(taken)"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in self?.show() }
        }
    }
}

// MARK: - settings window

/// One window that shows only what applies right now: the permissions still missing, the services
/// the chosen engines use, and a service's models only when asked for.
final class SettingsController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let grid = NSGridView(numberOfColumns: 3, rows: 0)
    private var recorders: [Slot: ShortcutField] = [:]
    private var keyFields: [Engine: NSSecureTextField] = [:], modelFields: [Engine: NSTextField] = [:]
    private var notes: [Engine: NSTextField] = [:], testButtons: [Engine: NSButton] = [:], more: [Engine: NSButton] = [:]
    private var serviceRows: [Engine: [NSGridRow]] = [:]   // keys, models, test result
    private var setupRows: [NSGridRow] = [], shortcutsHeader: NSGridRow!, servicesHeader: NSGridRow!
    private var lookPop: NSPopUpButton!, loginBox: NSButton!
    private let languages = NSTextField()
    static let cloud: [Engine] = [.llama, .gemini, .scribe, .groq]

    /// What each permission lets umo do, and how to ask for it.
    private static let permissions: [(need: String, name: String, granted: () -> Bool, ask: () -> Void)] = [
        ("Paste into apps", "Accessibility", { Permissions.accessibility }, Permissions.askAccessibility),
        ("Read the screen", "Screen Recording", { Permissions.screen }, Permissions.askScreen),
        ("Dictate", "Microphone", { Permissions.microphone }, Permissions.askMicrophone),
    ]

    /// The cloud services the given engines need, in the order Settings lists them.
    static func services(for engines: [Engine]) -> [Engine] { cloud.filter(engines.contains) }

    private var inUse: [Engine] {
        SettingsController.services(for: Slot.allCases.filter { !$0.engines.isEmpty }.map(Prefs.engine))
    }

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
        func header(_ s: String) -> NSGridRow {
            let l = label(s); l.font = .systemFont(ofSize: 13, weight: .semibold)
            let row = grid.addRow(with: [l])
            row.mergeCells(in: NSRange(location: 0, length: 3))
            row.cell(at: 0).xPlacement = .leading
            if grid.numberOfRows > 1 { row.topPadding = 16 }
            return row
        }
        func wide(_ row: NSGridRow) { row.mergeCells(in: NSRange(location: 1, length: 2)); row.cell(at: 1).xPlacement = .leading }

        // What still has to be allowed. Each row goes once it is, and the heading with the last one.
        setupRows = [header("Finish Setup")]
        for (i, p) in SettingsController.permissions.enumerated() {
            let ask = NSButton(title: "Allow \(p.name)…", target: self, action: #selector(allow(_:)))
            ask.bezelStyle = .rounded; ask.tag = i
            let row = grid.addRow(with: [label(p.need), ask])
            wide(row)
            setupRows.append(row)
        }

        shortcutsHeader = header("Shortcuts")
        for slot in Slot.allCases {
            let field = ShortcutField()
            field.shortcut = Prefs.shortcut(slot)
            field.accept = { [weak self] s in self?.setShortcut(slot, s) }
            recorders[slot] = field
            let controls = NSStackView(views: [field])
            controls.spacing = 10
            if !slot.engines.isEmpty {   // which engine reads the text or the speech
                let pop = NSPopUpButton()
                pop.addItems(withTitles: slot.engines.map(\.name))
                pop.selectItem(at: slot.engines.firstIndex(of: Prefs.engine(slot)) ?? 0)
                pop.tag = Slot.allCases.firstIndex(of: slot)!
                pop.target = self; pop.action = #selector(pickEngine(_:))
                pop.setAccessibilityLabel("\(slot.name) engine")
                controls.addArrangedSubview(pop)
            }
            wide(grid.addRow(with: [label(slot.name), controls]))
        }

        // One line per service that an engine above uses. The models sit behind the arrow.
        servicesHeader = header("Services")
        for engine in SettingsController.cloud {
            let tag = Engine.allCases.firstIndex(of: engine)!
            let keys = NSSecureTextField(string: Prefs.keyText(engine))
            keys.placeholderString = "API key"
            keys.setAccessibilityLabel("\(engine.name) API key")
            let models = NSTextField(string: Prefs.modelText(engine))
            let modelsName = engine == .llama ? "Tier" : "Models"
            models.setAccessibilityLabel("\(engine.name) \(modelsName.lowercased())")
            for f in [keys, models] { f.delegate = self; f.widthAnchor.constraint(equalToConstant: 270).isActive = true }
            let test = NSButton(title: "Test", target: self, action: #selector(testOrGetKey(_:)))
            test.bezelStyle = .rounded; test.tag = tag
            test.widthAnchor.constraint(equalToConstant: 84).isActive = true
            let arrow = NSButton(title: "", target: self, action: #selector(toggleModels(_:)))
            arrow.bezelStyle = .disclosure; arrow.setButtonType(.pushOnPushOff); arrow.tag = tag
            arrow.state = Prefs.modelText(engine) == Prefs.defaultModelText(engine) ? .off : .on   // changed models stay in view
            arrow.setAccessibilityLabel("\(engine.name) \(modelsName.lowercased())")
            arrow.toolTip = modelsName
            let side = NSStackView(views: [test, arrow]); side.spacing = 8
            let sub = label(modelsName); sub.textColor = .secondaryLabelColor
            let note = NSTextField(wrappingLabelWithString: "")
            note.font = .systemFont(ofSize: 12)
            note.preferredMaxLayoutWidth = 370
            let rows = [grid.addRow(with: [label(engine.name), keys, side]), grid.addRow(with: [sub, models]),
                        grid.addRow(with: [NSGridCell.emptyContentView, note])]
            wide(rows[2])
            serviceRows[engine] = rows
            keyFields[engine] = keys; modelFields[engine] = models; notes[engine] = note; testButtons[engine] = test; more[engine] = arrow
        }

        _ = header("General")
        lookPop = NSPopUpButton()
        lookPop.addItems(withTitles: BarLook.allCases.map(\.name))
        lookPop.target = self; lookPop.action = #selector(pickLook(_:))
        lookPop.setAccessibilityLabel("Menu bar shows")
        wide(grid.addRow(with: [label("Menu bar"), lookPop]))
        languages.stringValue = Prefs.languages.joined(separator: ", ")
        languages.placeholderString = "Any language"
        languages.toolTip = "Language codes, such as en, bn"
        languages.setAccessibilityLabel("Dictation languages")
        languages.delegate = self
        languages.widthAnchor.constraint(equalToConstant: 150).isActive = true
        wide(grid.addRow(with: [label("Dictate in"), languages]))
        loginBox = NSButton(checkboxWithTitle: "Open at login", target: self, action: #selector(toggleLogin(_:)))
        wide(grid.addRow(with: [NSGridCell.emptyContentView, loginBox]))
        let clear = NSButton(title: "Clear History…", target: self, action: #selector(clearHistory))
        clear.bezelStyle = .rounded
        wide(grid.addRow(with: [label("Clipboard"), clear]))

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
        refresh()
    }

    /// Shows the rows that apply right now, then sizes the window to them.
    private func refresh() {
        let missing = SettingsController.permissions.map { !$0.granted() }
        for (i, m) in missing.enumerated() { setupRows[i + 1].isHidden = !m }
        setupRows[0].isHidden = !missing.contains(true)
        shortcutsHeader.topPadding = missing.contains(true) ? 16 : 0
        let used = inUse
        servicesHeader.isHidden = used.isEmpty
        for engine in SettingsController.cloud {
            guard let rows = serviceRows[engine] else { continue }
            let on = used.contains(engine)
            rows[0].isHidden = !on
            rows[1].isHidden = !on || more[engine]?.state != .on
            rows[2].isHidden = !on || notes[engine]?.stringValue.isEmpty != false
        }
        nameTestButtons()
        lookPop.selectItem(at: BarLook.allCases.firstIndex(of: Prefs.barLook)!)
        loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        fit()
    }

    /// With no key yet, the button fetches one; with a key, it tests it.
    private func nameTestButtons() {
        for (engine, button) in testButtons where button.isEnabled {
            button.title = keyFields[engine]?.stringValue.trimmingCharacters(in: .whitespaces).isEmpty == true ? "Get Key…" : "Test"
        }
    }

    private func fit() {
        guard let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content.fittingSize))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)   // the title bar stays where it is
        if frame != window.frame { window.setFrame(frame, display: true, animate: window.isVisible) }
    }

    func show() {
        refresh()
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Test hook (`umo --shot out.png --settings [--test] [--granted] [--models]`): picture of this window without taking focus.
    func debugShot(to path: String, runTests: Bool, models: Bool) {
        if models { more.values.forEach { $0.state = .on } }
        refresh()
        window.center()
        window.orderFrontRegardless()
        if runTests { inUse.forEach { test($0) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + (runTests ? 9 : 0.8)) {
            if let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(self.window.windowNumber), [.bestResolution]) {
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: changes

    /// Saves the shortcut, or returns the name of the action that already has those keys.
    private func setShortcut(_ slot: Slot, _ s: Shortcut?) -> String? {
        if let s, let other = Prefs.owner(of: s, except: slot) { return other.name }
        Prefs.setShortcut(slot, s)   // the recorder re-registers the hotkeys when it stops
        return nil
    }

    @objc private func pickEngine(_ sender: NSPopUpButton) {
        let slot = Slot.allCases[sender.tag], engine = slot.engines[sender.indexOfSelectedItem]
        Prefs.setEngine(slot, engine)
        refresh()
        if let field = keyFields[engine], field.stringValue.isEmpty { window.makeFirstResponder(field) }   // its key is the next thing needed
    }

    @objc private func toggleModels(_ sender: NSButton) { refresh() }

    @objc private func pickLook(_ sender: NSPopUpButton) {
        Prefs.barLook = BarLook.allCases[sender.indexOfSelectedItem]
        (NSApp.delegate as? AppDelegate)?.applyBarLook()
    }

    @objc private func toggleLogin(_ sender: NSButton) {
        do {
            if sender.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { Toast.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", seconds: 5) }
        sender.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "Pinned items stay."
        alert.addButton(withTitle: "Clear").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { Store.shared.clearUnpinned() } }
    }

    private func save() {
        Prefs.languages = languages.stringValue.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
        languages.stringValue = Prefs.languages.joined(separator: ", ")   // shown as it was understood
        for engine in SettingsController.cloud {
            if let f = keyFields[engine], f.stringValue != Prefs.keyText(engine) { Prefs.setKeyText(engine, f.stringValue) }
            if let f = modelFields[engine] {
                Prefs.setModelText(engine, f.stringValue)
                f.stringValue = Prefs.modelText(engine)   // an emptied field falls back to the default
            }
        }
    }

    func controlTextDidChange(_ obj: Notification) { nameTestButtons() }

    func controlTextDidEndEditing(_ obj: Notification) { save() }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }   // back from System Settings: a permission may be allowed now

    func windowDidResignKey(_ notification: Notification) { recorders.values.forEach { $0.stop() } }

    func windowWillClose(_ notification: Notification) {
        window.makeFirstResponder(nil)   // commit a field still being edited
        save()
        recorders.values.forEach { $0.stop() }
    }

    @objc private func allow(_ sender: NSButton) { SettingsController.permissions[sender.tag].ask() }

    @objc private func testOrGetKey(_ sender: NSButton) {
        let engine = Engine.allCases[sender.tag]
        if keyFields[engine]?.stringValue.trimmingCharacters(in: .whitespaces).isEmpty == true {
            if let page = engine.keyPage { NSWorkspace.shared.open(page) }
        } else { test(engine) }
    }

    /// Tries the saved keys and models for real, and says what came back. OCR services read a small generated picture.
    private func test(_ engine: Engine) {
        guard let button = testButtons[engine] else { return }
        window.makeFirstResponder(nil)
        save()
        let picture = NSImage(size: NSSize(width: 420, height: 120), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("umo 2026" as NSString).draw(at: NSPoint(x: 40, y: 30), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 48), .foregroundColor: NSColor.black])
            return true
        }
        guard let png = picture.png else { return }
        note(engine, "Testing…", .secondaryLabelColor)
        button.isEnabled = false
        DispatchQueue.global().async {
            let start = Date()
            let result = Result { try engine == .groq ? Dictation.checkGroq() : engine == .scribe ? Dictation.checkScribe() : OCR.read(png, engine) }
            let took = String(format: "%.1f s", Date().timeIntervalSince(start))
            DispatchQueue.main.async {
                button.isEnabled = true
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
        refresh()
    }
}
