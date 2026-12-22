import AppKit
import BlueClipboardCore
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI

enum ClipboardAccess {
    /// True when macOS denies background clipboard reads for this app.
    static var isBlocked: Bool {
        if #available(macOS 15.4, *) { return Profile.pasteboard.accessBehavior == .alwaysDeny }
        return false
    }
    static var asksEachTime: Bool {
        if #available(macOS 15.4, *) { return Profile.pasteboard.accessBehavior == .ask }
        return false
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let model: AppModel
    private(set) var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "BlueClipboard Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            window.delegate = self
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Recording turns hotkeys off and takes every key press, so it must end with the window.
    func windowWillClose(_ notification: Notification) { window = nil; model.hotkeys.stopRecording() }
}

struct SettingsView: View {
    let model: AppModel
    var body: some View {
        TabView {
            GeneralSettings(settings: model.settings).tabItem { Label("General", systemImage: "gearshape") }
            HotkeySettings(settings: model.settings, center: model.hotkeys).tabItem { Label("Hotkeys", systemImage: "keyboard") }
        }
        .padding(12).frame(width: 560, height: 560)
    }
}

#if DEBUG
@MainActor
enum NSHostingViewFactory {
    static func hotkeys(_ model: AppModel) -> NSView {
        NSHostingView(rootView: HotkeySettings(settings: model.settings, center: model.hotkeys).frame(width: 560, height: 560))
    }
}
#endif

private struct GeneralSettings: View {
    @ObservedObject var settings: AppSettings
    @State private var trusted = AXIsProcessTrusted()
    @State private var blocked = ClipboardAccess.isBlocked
    @State private var asks = ClipboardAccess.asksEachTime
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Permissions") {
                LabeledContent {
                    if trusted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else { Button("Allow…") { AppModel.requestAccessibility() } }
                } label: {
                    Text("Accessibility")
                    Text("Lets BlueClipboard press ⌘C and ⌘V for you. Slots need it. Without it, picking from the history only copies.")
                }
                LabeledContent {
                    // macOS lists the app in that pane only after it has asked for access once.
                    if blocked || asks {
                        Button("Open Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!)
                        }
                    }
                } label: {
                    Text("Clipboard access")
                    Text(blocked ? "Blocked by macOS, so new copies are not saved. Allow BlueClipboard under “Paste from Other Apps”."
                         : asks ? "macOS asks each time. Set BlueClipboard to always allow under “Paste from Other Apps”."
                         : "macOS may ask the first time you copy something. Allow it, so copies can be saved.")
                }
            }
            Section {
                Picker("When using slots, the normal clipboard is", selection: $settings.keepsMainClipboard) {
                    Text("Left unchanged").tag(true)
                    Text("Replaced by the slot’s content").tag(false)
                }
                .pickerStyle(.radioGroup)
            } header: { Text("Slots") } footer: {
                Text("Picking an item from the history always makes it the normal clipboard.").foregroundStyle(.secondary)
            }
            Section("App") {
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setLogin))
                if let loginError { Text(loginError).foregroundStyle(.red) }
                LabeledContent("History", value: "Last 500 items, plus pinned items. Stored only on this Mac.")
            }
        }
        .formStyle(.grouped)
        .onReceive(refresh) { _ in
            trusted = AXIsProcessTrusted()
            blocked = ClipboardAccess.isBlocked
            asks = ClipboardAccess.asksEachTime
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = "Could not change this: \(error.localizedDescription)" }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct HotkeySettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var center: HotkeyCenter
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                row(.openPanel)
                LabeledContent("All slot hotkeys") {
                    Menu("Choose a Set") {
                        Button("⌃⌥ paste, ⌃⌥⇧ copy") { setAll(.controlOption) }
                        Button("⌥ paste, ⌥⇧ copy") { setAll(.option) }
                        Button("⌥⌘ paste, ⌥⇧⌘ copy") { setAll(.commandOption) }
                    }.fixedSize()
                }
                if let message { Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
            Section("Paste from a slot") { ForEach(1...9, id: \.self) { row(.pasteSlot($0)) } }
            Section("Copy the selection to a slot") { ForEach(1...9, id: \.self) { row(.copySlot($0)) } }
            Section { Button("Reset All Hotkeys") { center.stopRecording(); message = nil; settings.resetHotkeys() } }
        }
        .formStyle(.grouped)
        .onDisappear { center.stopRecording() }
    }

    private func row(_ action: HotkeyAction) -> some View {
        LabeledContent {
            if center.recording == action {
                Text("Press keys").foregroundStyle(.secondary)
                Button("Cancel") { center.stopRecording() }
            } else {
                Menu(settings.hotkeys[action]?.label ?? "Off") {
                    ForEach(action.presets, id: \.self) { combo in Button(combo.label) { set(combo, for: action) } }
                    Divider()
                    Button("Record Custom…") { record(action) }
                    Button("Turn Off") { set(nil, for: action) }
                }
                .fixedSize()
                .accessibilityLabel("\(action.title) hotkey")
            }
        } label: {
            Text(action.title)
            if center.failed.contains(action) { Text("macOS did not accept this hotkey. Choose another.").foregroundStyle(.orange) }
        }
    }

    private func set(_ combo: KeyCombo?, for action: HotkeyAction) {
        center.stopRecording()
        message = settings.setHotkey(combo, for: action).map { "\(combo?.label ?? "") is already used by “\($0.title)”." }
    }

    private func setAll(_ modifiers: SlotModifiers) {
        center.stopRecording()
        message = settings.setAllSlots(modifiers).map { "Not changed. “\($0.title)” already uses one of these hotkeys." }
    }

    private func record(_ action: HotkeyAction) {
        message = nil
        center.startRecording(action) { event in
            if Int(event.keyCode) == kVK_Escape { center.stopRecording() }
            else if let combo = KeyCombo(event: event) { set(combo, for: action) }
            else { message = "Include ⌘, ⌥ or ⌃, or use a function key." }
        }
    }
}
