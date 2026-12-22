import AppKit
import BlueClipboardCore
import Combine

@MainActor
final class AppModel {
    let settings = AppSettings()
    let hotkeys = HotkeyCenter()
    let store: ClipStore
    let monitor: ClipboardMonitor
    let engine: TransferEngine
    let toast = Toast()

    init() throws {
        store = try ClipStore(directory: Profile.directory)
        monitor = ClipboardMonitor(pasteboard: Profile.pasteboard, store: store)
        engine = TransferEngine(pasteboard: Profile.pasteboard, monitor: monitor, store: store, keys: SystemKeys()) {
            [settings] in settings.keepsMainClipboard
        }
    }

    func perform(_ operation: @escaping @MainActor (TransferEngine) async -> TransferResult) {
        Task { report(await operation(engine)) }
    }

    func report(_ result: TransferResult) {
        switch result {
        case .pasted: break
        case .copied(let n): toast.show("Copied to slot \(n)", symbol: "\(n).square.fill")
        case .copiedOnly: toast.show("Copied. Press ⌘V to paste", symbol: "doc.on.clipboard")
        case .slotEmpty(let n): toast.show("Slot \(n) is empty", symbol: "\(n).square")
        case .nothingCopied: toast.show("Nothing was selected to copy", symbol: "exclamationmark.triangle")
        case .protectedContent: toast.show("Not saved: marked as confidential", symbol: "lock.fill")
        case .keysHeld: toast.show("Let go of the shortcut keys, then try again", symbol: "keyboard")
        case .clipboardBlocked: toast.show("macOS is blocking clipboard access. See Settings", symbol: "hand.raised.fill")
        case .failed: toast.show(store.lastError ?? "That item could not be saved or read", symbol: "exclamationmark.triangle")
        case .needsAccessibility:
            toast.show("Slots need Accessibility access. See Settings", symbol: "hand.raised.fill")
            Self.requestAccessibility()
        }
    }

    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: AppModel!
    private var panel: PanelController!
    private var settingsWindow: SettingsWindow!
    private var statusItem: NSStatusItem!
    private var subscriptions: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { model = try AppModel() } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "BlueClipboard cannot open its storage folder"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        settingsWindow = SettingsWindow(model: model)
        panel = PanelController(model: model, openSettings: { [weak self] in self?.openSettings() })
        makeMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self
        model.monitor.$isPaused.sink { [weak self] paused in
            let image = NSImage(systemSymbolName: paused ? "pause.rectangle" : "list.clipboard",
                                accessibilityDescription: paused ? "BlueClipboard, paused" : "BlueClipboard")
            self?.statusItem.button?.image = image
        }.store(in: &subscriptions)

        model.hotkeys.onPress = { [weak self] action in
            guard let self else { return }
            switch action {
            case .openPanel: panel.toggle()
            case .pasteSlot(let n): model.perform { await $0.pasteSlot(n) }
            case .copySlot(let n): model.perform { await $0.copyToSlot(n) }
            }
        }
        model.settings.$hotkeys.sink { [weak self] in self?.model.hotkeys.register($0) }.store(in: &subscriptions)
        model.monitor.start()
        #if DEBUG
        SelfCheck.runIfRequested(model: model, panel: panel, settings: settingsWindow)
        #endif
        if Profile.defaults.object(forKey: "welcomed") == nil {
            Profile.defaults.set(true, forKey: "welcomed")
            openSettings()
        }
    }

    /// Opening the app again, for example from Finder, shows the history.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel.show()
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let shortcut = model.settings.hotkeys[.openPanel].map { "   " + $0.label } ?? ""
        menu.addItem(item("Open History" + shortcut, #selector(openPanel)))
        menu.addItem(item(model.monitor.isPaused ? "Resume Saving Copies" : "Pause Saving Copies", #selector(togglePause)))
        menu.addItem(.separator())
        menu.addItem(item("Clear History…", #selector(clearHistory)))
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Quit BlueClipboard", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// Menu bar apps have no visible main menu, but text fields and windows need these shortcuts.
    private func makeMainMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let main = NSMenu()
        for menu in [NSMenu(title: "BlueClipboard"), edit, window] {
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }
        NSApp.mainMenu = main
    }

    @objc private func openPanel() { panel.show() }
    @objc private func togglePause() { model.monitor.isPaused.toggle() }
    @objc private func openSettings() { panel.hide(); settingsWindow.show() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func clearHistory() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "This cannot be undone. Pinned items and slots are kept."
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { model.store.clearHistory() }
    }
}
