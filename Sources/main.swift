import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// Sends ⌘V to the app the user was in. Needs Accessibility; without it the item is still on the clipboard.
enum Paster {
    static func paste() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(prompt) else { Toast.show("Copied", symbol: "checkmark.circle.fill"); return }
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
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var panel = PanelController()
    private lazy var settings = SettingsController()
    private var loginItem: NSMenuItem!
    private var slotItems: [Slot: NSMenuItem] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        if let out = arg("--shot") {   // test hook: picture of a window, no hotkeys, no clipboard watching
            if let look = arg("--look") { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
            if args.contains("--settings") { settings.debugShot(to: out, runTests: args.contains("--test")) }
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

        status.button?.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "umo")
        let menu = NSMenu()
        menu.delegate = self
        func add(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            return item
        }
        slotItems = [.clipboard: add("Clipboard", #selector(openClipboard)),
                     .english: add("Copy Text from Screen", #selector(ocrEnglish)),
                     .bangla: add("Copy Bangla Text from Screen", #selector(ocrBangla))]
        menu.addItem(.separator())
        slotItems[.storage] = add("Storage", #selector(openStorage))
        slotItems[.privacy] = add("Privacy & Security", #selector(openPrivacy))
        menu.addItem(.separator())
        _ = add("Settings…", #selector(openSettings), ",")
        loginItem = add("Open at Login", #selector(toggleLogin))
        _ = add("Clear History…", #selector(clearHistory))
        menu.addItem(.separator())
        _ = add("Quit umo", #selector(quit), "q")
        status.menu = menu

        Store.shared.start()
        HotKeys.action = { [weak self] slot in self?.run(slot) }
        HotKeys.register()
        if args.contains("--show") { panel.show() }   // lets a script open the panel
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        for (slot, item) in slotItems {   // show the current shortcut next to each action
            let s = Prefs.shortcut(slot)
            item.keyEquivalent = s?.ch ?? ""
            item.keyEquivalentModifierMask = s?.flags ?? []
        }
    }

    private func run(_ slot: Slot) {
        if let pane = slot.pane { NSWorkspace.shared.open(pane) }
        else if slot == .clipboard { panel.toggle() }
        else { OCR.run(slot) }
    }

    @objc private func openClipboard() { panel.show() }
    @objc private func ocrEnglish() { OCR.run(.english) }
    @objc private func ocrBangla() { OCR.run(.bangla) }
    @objc private func openStorage() { run(.storage) }
    @objc private func openPrivacy() { run(.privacy) }
    @objc private func openSettings() { settings.show() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { Toast.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", seconds: 5) }
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "Pinned items stay."
        alert.addButton(withTitle: "Clear").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { Store.shared.clearUnpinned() }
    }
}

let args = CommandLine.arguments
if args.contains("--selftest") {
    selfTest()
} else if let i = args.firstIndex(of: "--ocr"), args.count > i + 2, let engine = Engine(rawValue: args[i + 1]) {
    // umo --ocr apple|gemini|llama image.png : read a file and print the text (same code path as the hotkeys)
    do { print(try OCR.read(Data(contentsOf: URL(fileURLWithPath: args[i + 2])), engine)) }
    catch { print("error: \(error.localizedDescription)"); exit(1) }
} else if let i = args.firstIndex(of: "--import-keys"), args.count > i + 2, let engine = Engine(rawValue: args[i + 1]) {
    // umo --import-keys gemini|llama keys.txt : copy keys from a file into umo's private key file
    Prefs.setKeyText(engine, (try? String(contentsOfFile: args[i + 2])) ?? "")
    print("\(Prefs.keys(engine).count) \(engine.name) key(s) saved")
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
