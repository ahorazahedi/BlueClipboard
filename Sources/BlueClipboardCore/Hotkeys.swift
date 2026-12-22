import Carbon.HIToolbox
import Foundation

public struct KeyCombo: Codable, Hashable {
    public var keyCode: UInt32
    public var modifiers: UInt32 // Carbon modifier mask

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public enum HotkeyAction: Hashable, Identifiable {
    case openPanel, pasteSlot(Int), copySlot(Int)

    public static let all: [HotkeyAction] = [.openPanel] + (1...9).map { .pasteSlot($0) } + (1...9).map { .copySlot($0) }

    public var id: String {
        switch self {
        case .openPanel: "panel"
        case .pasteSlot(let n): "paste\(n)"
        case .copySlot(let n): "copy\(n)"
        }
    }

    public var title: String {
        switch self {
        case .openPanel: "Open history"
        case .pasteSlot(let n): "Paste slot \(n)"
        case .copySlot(let n): "Copy to slot \(n)"
        }
    }

    /// Ready-made choices. The first one is the default.
    public var presets: [KeyCombo] {
        switch self {
        case .openPanel:
            let v = UInt32(kVK_ANSI_V)
            return [KeyCombo(keyCode: v, modifiers: UInt32(cmdKey | shiftKey)),
                    KeyCombo(keyCode: v, modifiers: UInt32(controlKey | optionKey)),
                    KeyCombo(keyCode: v, modifiers: UInt32(optionKey))]
        case .pasteSlot(let n): return SlotModifiers.allCases.map { $0.combo(slot: n, copy: false) }
        case .copySlot(let n): return SlotModifiers.allCases.map { $0.combo(slot: n, copy: true) }
        }
    }
}

public enum SlotModifiers: CaseIterable {
    case controlOption, option, commandOption

    var mask: Int {
        switch self {
        case .controlOption: controlKey | optionKey
        case .option: optionKey
        case .commandOption: cmdKey | optionKey
        }
    }

    public func combo(slot: Int, copy: Bool) -> KeyCombo {
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        return KeyCombo(keyCode: UInt32(digits[slot - 1]), modifiers: UInt32(copy ? mask | shiftKey : mask))
    }
}

/// The user's hotkey choices. A nil combo means the hotkey is turned off.
public struct HotkeyMap: Codable, Equatable {
    private var combos: [String: KeyCombo]

    public static var defaults: HotkeyMap {
        HotkeyMap(combos: Dictionary(uniqueKeysWithValues: HotkeyAction.all.map { ($0.id, $0.presets[0]) }))
    }

    public subscript(_ action: HotkeyAction) -> KeyCombo? { combos[action.id] }

    /// Returns the action that already uses the combo, and changes nothing in that case.
    public mutating func set(_ combo: KeyCombo?, for action: HotkeyAction) -> HotkeyAction? {
        if let combo, let owner = HotkeyAction.all.first(where: { $0 != action && self[$0] == combo }) { return owner }
        combos[action.id] = combo
        return nil
    }

    /// Changes all 18 slot hotkeys at once, or none if one is taken.
    public mutating func setAllSlots(_ modifiers: SlotModifiers) -> HotkeyAction? {
        var updated = self
        for n in 1...9 {
            updated.combos["paste\(n)"] = modifiers.combo(slot: n, copy: false)
            updated.combos["copy\(n)"] = modifiers.combo(slot: n, copy: true)
        }
        if let panel = self[.openPanel], updated.combos.contains(where: { $0.key != "panel" && $0.value == panel }) { return .openPanel }
        self = updated
        return nil
    }
}
