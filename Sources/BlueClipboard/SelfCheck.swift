#if DEBUG
import AppKit
import BlueClipboardCore
import Carbon.HIToolbox
import SwiftUI

/// Debug builds only. With BLUECLIPBOARD_TEST_PROFILE and BLUECLIPBOARD_SELF_CHECK=<folder> set,
/// drives the panel with key events and saves pictures of the windows, then quits.
@MainActor
enum SelfCheck {
    static func runIfRequested(model: AppModel, panel: PanelController, settings: SettingsWindow) {
        guard Profile.test != nil, let folder = ProcessInfo.processInfo.environment["BLUECLIPBOARD_SELF_CHECK"] else { return }
        let backdrop = NSWindow(contentRect: NSScreen.underMouse.frame, styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        Task {
            @MainActor func check(_ name: String, _ passed: Bool) { print(passed ? "ok  " : "FAIL", name) }
            @MainActor func settle() async { try? await Task.sleep(for: .milliseconds(250)) }
            @MainActor func save(_ window: NSWindow?, _ name: String) {
                guard let window, let image = capture([window, backdrop]) else { return check("picture \(name)", false) }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
            }
            @MainActor func press(_ key: Int, _ flags: NSEvent.ModifierFlags = [], _ chars: String = "") async {
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.window.windowNumber,
                                                context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: UInt16(key)) {
                    panel.window.sendEvent(event)
                }
                await settle()
            }

            // Colorful window behind the others, so the pictures show only this app and glass has something to refract.
            backdrop.contentView = NSHostingView(rootView: LinearGradient(colors: [.orange, .pink, .blue, .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
            backdrop.orderFrontRegardless()
            await settle()
            check("all 19 hotkeys registered", model.hotkeys.failed.isEmpty)
            check("copy key resolves", KeyLayout.keyCode(for: "c") == kVK_ANSI_C)
            check("paste key resolves", KeyLayout.keyCode(for: "v") == kVK_ANSI_V)
            let before = NSWorkspace.shared.frontmostApplication?.processIdentifier
            panel.show(); await settle()
            check("panel is key", panel.window.isKeyWindow)
            check("search field has focus", panel.window.firstResponder is NSTextView)
            check("front app is unchanged", NSWorkspace.shared.frontmostApplication?.processIdentifier == before)
            save(panel.window, "history")
            await press(kVK_DownArrow)
            check("down arrow", panel.state.selection == 1)
            let id = model.store.ordered[1].id
            await press(kVK_ANSI_P, .command, "p")
            check("pin", model.store.ordered.first?.id == id && model.store.ordered.first?.pinned == true)
            for (key, char) in [(kVK_ANSI_R, "r"), (kVK_ANSI_O, "o"), (kVK_ANSI_O, "o"), (kVK_ANSI_M, "m")] { await press(key, [], char) }
            check("typing searches", panel.state.query == "room")
            save(panel.window, "search")
            await press(kVK_Escape)
            check("escape clears search", panel.state.query.isEmpty && panel.window.isVisible)
            let count = model.store.history.count
            await press(kVK_Delete, .command)
            check("delete", model.store.history.count == count - 1)
            for (n, clip) in model.store.ordered.prefix(3).enumerated() {
                model.store.setSlot(n + 1, payload: model.store.payload(for: clip)!, sourceName: clip.sourceName)
            }
            await press(kVK_Tab)
            check("tab shows slots", panel.state.tab == .slots)
            save(panel.window, "slots")
            await press(kVK_Escape)
            check("escape closes", !panel.window.isVisible)
            model.toast.show("Copied to slot 3", symbol: "3.square.fill"); await settle()
            save(model.toast.window, "toast")
            settings.show(); await settle()
            save(settings.window, "settings")
            settings.window?.contentView = NSHostingViewFactory.hotkeys(model)
            await settle()
            save(settings.window, "hotkeys")
            let custom = KeyCombo(keyCode: UInt32(kVK_F9), modifiers: UInt32(controlKey | cmdKey))
            model.hotkeys.startRecording(.openPanel) { event in
                if let combo = KeyCombo(event: event) {
                    model.hotkeys.stopRecording()
                    _ = model.settings.setHotkey(combo, for: .openPanel)
                }
            }
            @MainActor func post(_ key: Int, _ flags: NSEvent.ModifierFlags, _ window: NSWindow?) async {
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                                                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(key)) {
                    NSApp.postEvent(event, atStart: false)
                }
                await settle()
            }
            await post(kVK_F9, [.control, .command, .function], settings.window)
            check("recorded hotkey is set", model.settings.hotkeys[.openPanel] == custom)
            check("recorded hotkey registers", model.hotkeys.failed.isEmpty && model.hotkeys.recording == nil)
            check("recorded hotkey is saved", AppSettings().hotkeys[.openPanel] == custom)
            model.hotkeys.startRecording(.openPanel) { _ in }
            settings.window?.close(); await settle()
            check("closing Settings ends recording", model.hotkeys.recording == nil)
            panel.show(); await settle()
            await post(kVK_DownArrow, [], panel.window)
            check("panel gets keys afterwards", panel.state.selection == 1)
            // Bars float over the list, so check that they never cover the selected row.
            NSApp.appearance = NSAppearance(named: .aqua)
            for n in 1...30 { model.store.add(ClipPayload(items: [["public.utf8-plain-text": Data("Long list item \(n)".utf8)]]), sourceName: "Test") }
            panel.show(); await settle()
            save(panel.window, "light-top")
            for _ in 0..<20 { await press(kVK_DownArrow) }
            save(panel.window, "light-down")
            for _ in 0..<12 { await press(kVK_UpArrow) }
            save(panel.window, "light-up")
            for _ in 0..<8 { await press(kVK_UpArrow) }
            save(panel.window, "light-back")
            await press(kVK_Tab)
            save(panel.window, "light-slots")
            model.toast.show("Copied to slot 3", symbol: "3.square.fill"); await settle()
            save(model.toast.window, "light-toast")
            settings.show(); await settle()
            save(settings.window, "light-settings")
            NSApp.terminate(nil)
        }
    }

    /// Pictures this app's own windows, which needs no Screen Recording access. The function is
    /// no longer in the SDK, so it is looked up by name.
    private static func capture(_ windows: [NSWindow]) -> CGImage? {
        typealias Function = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"),
              let front = windows.first, let screen = NSScreen.screens.first else { return nil }
        var ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        guard let list = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
        var frame = front.frame.insetBy(dx: -20, dy: -20)
        frame.origin.y = screen.frame.maxY - frame.maxY
        return unsafeBitCast(symbol, to: Function.self)(frame, list, 0)?.takeRetainedValue()
    }
}
#endif
