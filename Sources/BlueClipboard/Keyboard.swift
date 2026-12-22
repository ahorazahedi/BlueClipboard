import AppKit
import BlueClipboardCore
import Carbon.HIToolbox

/// Sends Command-C and Command-V to the frontmost app. Needs Accessibility access.
@MainActor
final class SystemKeys: KeySending {
    var isAllowed: Bool { AXIsProcessTrusted() }

    func waitForModifierRelease() async -> Bool {
        let held: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        for _ in 0..<200 { // 3 seconds
            if CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: held) { return true }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return false
    }

    func sendCopy() { press("c", fallback: kVK_ANSI_C) }
    func sendPaste() { press("v", fallback: kVK_ANSI_V) }

    private func press(_ character: String, fallback: Int) {
        let code = CGKeyCode(KeyLayout.keyCode(for: character) ?? fallback)
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }
}

enum KeyLayout {
    /// Finds the key that types a Latin character with Command held. Non-Latin layouts, such as
    /// Persian, fall back to the Latin layout that macOS uses for shortcuts.
    static func keyCode(for character: String) -> Int? {
        let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        let latin = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        for source in [current, latin].compactMap({ $0 }) {
            if let code = (0..<128).first(where: { translate($0, modifiers: cmdKey, source: source) == character }) { return code }
        }
        return nil
    }

    static func label(for code: UInt32) -> String {
        if let name = named[Int(code)] { return name }
        guard let latin = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let text = translate(Int(code), modifiers: 0, source: latin), !text.isEmpty else { return "Key \(code)" }
        return text.uppercased()
    }

    private static let named: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
    static let functionKeys: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]

    private static func translate(_ code: Int, modifiers: Int, source: TISInputSource) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var dead: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), UInt32((modifiers >> 8) & 0xFF),
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &dead, chars.count, &length, &chars)
            return status == noErr ? String(utf16CodeUnits: chars, count: length) : nil
        }
    }
}

extension KeyCombo {
    var label: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + KeyLayout.label(for: keyCode)
    }

    init?(event: NSEvent) {
        var mask = 0
        if event.modifierFlags.contains(.control) { mask |= controlKey }
        if event.modifierFlags.contains(.option) { mask |= optionKey }
        if event.modifierFlags.contains(.shift) { mask |= shiftKey }
        if event.modifierFlags.contains(.command) { mask |= cmdKey }
        // Without a real modifier, the hotkey would block normal typing.
        guard mask & (controlKey | optionKey | cmdKey) != 0 || KeyLayout.functionKeys.contains(Int(event.keyCode)) else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(mask))
    }
}

/// System-wide hotkeys through Carbon, which needs no permission.
@MainActor
final class HotkeyCenter: ObservableObject {
    /// Hotkeys macOS refused to register.
    @Published private(set) var failed: Set<HotkeyAction> = []
    var onPress: (HotkeyAction) -> Void = { _ in }

    @Published private(set) var recording: HotkeyAction?

    private var refs: [EventHotKeyRef] = []
    private var current: HotkeyMap?
    private var keyMonitor: Any?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let context, HotkeyAction.all.indices.contains(Int(id.id)) else { return noErr }
            let center = Unmanaged<HotkeyCenter>.fromOpaque(context).takeUnretainedValue()
            let action = HotkeyAction.all[Int(id.id)]
            MainActor.assumeIsolated { center.onPress(action) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func register(_ map: HotkeyMap) {
        current = map
        guard recording == nil else { return } // stopRecording registers them
        unregister()
        var failures: Set<HotkeyAction> = []
        for (index, action) in HotkeyAction.all.enumerated() {
            guard let combo = map[action] else { continue }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, EventHotKeyID(signature: 0x424C_5545, id: UInt32(index)),
                                             GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { failures.insert(action) }
        }
        failed = failures
    }

    /// Turns hotkeys off so that existing ones can be typed, and sends key presses to `onKey`.
    func startRecording(_ action: HotkeyAction, onKey: @escaping @MainActor (NSEvent) -> Void) {
        stopRecording()
        recording = action
        unregister()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { onKey(event) }
            return nil
        }
    }

    func stopRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        guard recording != nil else { return }
        recording = nil
        if let current { register(current) }
    }

    private func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
    }
}
