import BlueClipboardCore
import Foundation

@MainActor
final class AppSettings: ObservableObject {
    private let defaults = Profile.defaults

    /// True: slots leave the normal clipboard unchanged. False: slot content replaces it.
    @Published var keepsMainClipboard: Bool { didSet { defaults.set(keepsMainClipboard, forKey: "keepsMainClipboard") } }
    @Published private(set) var hotkeys: HotkeyMap {
        didSet { defaults.set(try? JSONEncoder().encode(hotkeys), forKey: "hotkeys") }
    }

    init() {
        keepsMainClipboard = defaults.object(forKey: "keepsMainClipboard") as? Bool ?? true
        hotkeys = defaults.data(forKey: "hotkeys").flatMap { try? JSONDecoder().decode(HotkeyMap.self, from: $0) } ?? .defaults
    }

    /// Returns the conflicting action, or nil when the change was made.
    func setHotkey(_ combo: KeyCombo?, for action: HotkeyAction) -> HotkeyAction? {
        var map = hotkeys
        if let owner = map.set(combo, for: action) { return owner }
        hotkeys = map
        return nil
    }

    func setAllSlots(_ modifiers: SlotModifiers) -> HotkeyAction? {
        var map = hotkeys
        if let owner = map.setAllSlots(modifiers) { return owner }
        hotkeys = map
        return nil
    }

    func resetHotkeys() { hotkeys = .defaults }
}
