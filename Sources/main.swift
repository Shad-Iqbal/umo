import AppKit
import Carbon.HIToolbox

/// Sends ⌘V to the app the user was in. Needs Accessibility; without it the item is still on the clipboard.
enum Paster {
    static func paste() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(prompt) else {   // say why nothing was pasted, and lead to the fix
            Toast.show("Copied. Allow Accessibility to paste", symbol: "exclamationmark.triangle.fill", seconds: 6, action: Permissions.askAccessibility)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {   // let the previous window take focus back
            let src = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = .maskCommand
                e?.post(tap: .cgAnnotatedSessionEventTap)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var rates = (up: 0.0, down: 0.0)
    private lazy var panel = PanelController()
    private lazy var settings = SettingsController()
    private var setupItems: [NSMenuItem] = []   // only in the menu while a permission is missing
    private var slotItems: [Slot: NSMenuItem] = [:]
    private var shown = ""                       // what the menu bar item is drawing now

    static func showSettings() { (NSApp.delegate as? AppDelegate)?.openSettings() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        if let out = arg("--shot") {   // test hook: picture of a window, no hotkeys, no clipboard watching
            if let look = arg("--look") { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
            Permissions.pretend = args.contains("--granted")
            if args.contains("--meter") { NetMeter.shared.debugShot(to: out, look: BarLook(rawValue: arg("--bar") ?? "") ?? .speed) }
            else if let what = arg("--bars") { Bars.debugShot(to: out, what: what) }
            else if let words = arg("--toast") { Toast.debugShot(to: out, text: words, symbol: arg("--symbol") ?? "checkmark.circle.fill", clickable: args.contains("--go")) }
            else if args.contains("--settings") { settings.debugShot(to: out, runTests: args.contains("--test"), models: args.contains("--models")) }
            else { panel.debugShot(to: out, query: arg("--query") ?? "", down: Int(arg("--down") ?? "") ?? 0, kind: arg("--kind")) }
            return
        }
        let me = Bundle.main.bundleIdentifier ?? ""
        if NSRunningApplication.runningApplications(withBundleIdentifier: me).count > 1 { NSApp.terminate(nil) }   // one instance

        // No visible menu bar of our own, but text fields need these for ⌘X ⌘C ⌘V ⌘A, and windows for ⌘W.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let main = NSMenu()
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main

        status.menu = buildMenu()

        Store.shared.start()
        HotKeys.action = { [weak self] slot in self?.run(slot) }
        HotKeys.released = { slot in if slot == .dictate { Dictation.release() } }
        HotKeys.onEscape = { Dictation.cancel() }
        Dictation.onChange = { [weak self] _ in self?.refreshStatus() }
        NetMeter.shared.onRate = { [weak self] up, down in self?.rates = (up, down); self?.refreshStatus() }
        applyBarLook()
        HotKeys.register()
        if args.contains("--show") { panel.show() }   // lets a script open the panel

        // First launch: umo has no window of its own, so open Settings once. It lists what to allow and every shortcut.
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            if !Permissions.accessibility || !Permissions.screen { settings.show() }
        }
    }

    /// Actions first, then the two System Settings pages, then Settings and Quit. Housekeeping lives in Settings.
    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        func add(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            return item
        }
        setupItems = [add("Finish Setup…", #selector(openSettings)), .separator()]
        menu.addItem(setupItems[1])
        slotItems = [.clipboard: add("Clipboard", #selector(openClipboard)),
                     .english: add("Copy Text from Screen", #selector(ocrEnglish)),
                     .bangla: add("Copy Bangla Text from Screen", #selector(ocrBangla)),
                     .dictate: add("Dictate", #selector(dictate))]
        menu.addItem(.separator())
        slotItems[.storage] = add("Storage", #selector(openStorage))
        slotItems[.privacy] = add("Privacy & Security", #selector(openPrivacy))
        menu.addItem(.separator())
        _ = add("Settings…", #selector(openSettings), ",")
        _ = add("Quit umo", #selector(quit), "q")
        return menu
    }

    /// Matches the menu bar item to Settings: the clipboard icon, the network speed, or both.
    func applyBarLook() {
        NetMeter.shared.run(Prefs.barLook != .icon)
        refreshStatus()
    }

    private func refreshStatus() {
        guard let button = status.button else { return }
        let look = Prefs.barLook
        let now = Dictation.recording ? "mic" : look.rawValue + (look == .icon ? "" : " \(NetMeter.rate(rates.up)) \(NetMeter.rate(rates.down))")
        guard now != shown else { return }   // most seconds the numbers are the same: draw nothing
        shown = now
        let usual = look == .icon ? NSImage(systemSymbolName: NetMeter.symbol, accessibilityDescription: "umo")
            : NetMeter.barImage(icon: look == .both, up: rates.up, down: rates.down)
        if Dictation.recording, let mic = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil) {
            // A red microphone in every look, drawn at the usual width so nothing in the menu bar moves.
            let image = NSImage(size: usual?.size ?? mic.size, flipped: false) { rect in
                mic.draw(in: NSRect(x: ((rect.width - mic.size.width) / 2).rounded(), y: ((rect.height - mic.size.height) / 2).rounded(),
                                    width: mic.size.width, height: mic.size.height))
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = "umo, listening"
            button.image = image
            button.contentTintColor = .systemRed
        } else {
            button.image = usual
            button.contentTintColor = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let ready = Permissions.accessibility && Permissions.screen
        setupItems.forEach { $0.isHidden = ready }
        for (slot, item) in slotItems {   // show the current shortcut next to each action
            let s = Prefs.shortcut(slot)
            item.keyEquivalent = s?.menuKey ?? ""
            item.keyEquivalentModifierMask = s?.flags ?? []
        }
        slotItems[.dictate]?.title = Dictation.recording ? "Stop Dictation" : "Dictate"
    }

    private func run(_ slot: Slot) {
        if let pane = slot.pane { NSWorkspace.shared.open(pane) }
        else if slot == .clipboard { panel.toggle() }
        else if slot == .dictate { Dictation.press() }
        else { OCR.run(slot) }
    }

    @objc private func openClipboard() { panel.show() }
    @objc private func ocrEnglish() { OCR.run(.english) }
    @objc private func ocrBangla() { OCR.run(.bangla) }
    @objc private func dictate() { Dictation.press(); Dictation.release() }   // a click is a tap: starts, or stops
    @objc private func openStorage() { run(.storage) }
    @objc private func openPrivacy() { run(.privacy) }
    @objc func openSettings() { settings.show() }
    @objc private func quit() { NSApp.terminate(nil) }
}

let args = CommandLine.arguments
if args.contains("--selftest") {
    selfTest()
} else if let i = args.firstIndex(of: "--ocr"), args.count > i + 2, let engine = Engine(rawValue: args[i + 1]) {
    // umo --ocr apple|gemini|llama image.png : read a file and print the text (same code path as the hotkeys)
    do { print(try OCR.read(Data(contentsOf: URL(fileURLWithPath: args[i + 2])), engine)) }
    catch { print("error: \(error.localizedDescription)"); exit(1) }
} else if let i = args.firstIndex(of: "--transcribe"), args.count > i + 2, let engine = Engine(rawValue: args[i + 1]) {
    // umo --transcribe gemini|scribe|groq speech.wav : print the transcript (same code path as dictation)
    do { print(try Dictation.transcribe(Data(contentsOf: URL(fileURLWithPath: args[i + 2])), engine)) }
    catch { print("error: \(error.localizedDescription)"); exit(1) }
} else if let i = args.firstIndex(of: "--live"), args.count > i + 1 {
    // umo --live speech.wav : stream a recording to Scribe live at speaking pace; prints the text and how long it took after the end
    let wav = try Data(contentsOf: URL(fileURLWithPath: args[i + 1]))
    guard let live = Live(languages: Prefs.languages, read: Live.playing(wav)) else { print("error: add an ElevenLabs Scribe key"); exit(1) }
    Thread.sleep(forTimeInterval: Double(Dictation.samples(wav).count) / Double(Dictation.rate) + 0.3)
    let stopped = Date()
    do { let text = try live.finish(); print(text); print(String(format: "after the end: %.1f s", Date().timeIntervalSince(stopped))) }
    catch { print("error: \(error.localizedDescription)"); exit(1) }
} else if let i = args.firstIndex(of: "--dictate"), args.count > i + 1 {
    // umo --dictate speech.wav : what a dictation would type, with the chosen service and the fallbacks
    do { print(try Dictation.transcribe(Data(contentsOf: URL(fileURLWithPath: args[i + 1])), from: Prefs.engine(.dictate))) }
    catch { print("error: \(error.localizedDescription)"); exit(1) }
} else if args.contains("--menu") {
    // umo --menu [--granted] : print the menu as it would open now (hidden items in brackets)
    Permissions.pretend = args.contains("--granted")
    let delegate = AppDelegate(), menu = delegate.buildMenu()
    delegate.menuNeedsUpdate(menu)
    for item in menu.items {
        let line = item.isSeparatorItem ? "---" : item.title + (item.keyEquivalent.isEmpty ? "" : "  [\(item.keyEquivalent)]")
        print(item.isHidden ? "(hidden: \(line))" : line)
    }
} else if args.contains("--net") {
    // umo --net : the download and upload speed over the next two seconds
    let a = NetMeter.counters(); Thread.sleep(forTimeInterval: 2); let b = NetMeter.counters()
    let rx = b.reduce(0.0) { $0 + Double($1.value.rx &- (a[$1.key]?.rx ?? $1.value.rx)) } / 2
    let tx = b.reduce(0.0) { $0 + Double($1.value.tx &- (a[$1.key]?.tx ?? $1.value.tx)) } / 2
    print("down \(NetMeter.rate(rx))  up \(NetMeter.rate(tx))  interfaces \(b.keys.sorted().joined(separator: " "))")
} else if let i = args.firstIndex(of: "--import-keys"), args.count > i + 2, let engine = Engine(rawValue: args[i + 1]) {
    // umo --import-keys gemini|llama|groq|scribe keys.txt : copy keys from a file into umo's private key file
    Prefs.setKeyText(engine, (try? String(contentsOfFile: args[i + 2])) ?? "")
    print("\(Prefs.keys(engine).count) \(engine.name) key(s) saved")
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
