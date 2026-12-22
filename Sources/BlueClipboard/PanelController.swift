import AppKit
import BlueClipboardCore
import Carbon.HIToolbox
import SwiftUI

private final class KeyPanel: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && onKey(event) { return }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKey(event) || super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class PanelState: ObservableObject {
    enum Tab: String, CaseIterable { case history = "History", slots = "Slots" }
    @Published var tab = Tab.history { didSet { selection = 0 } }
    @Published var query = "" { didSet { selection = 0 } }
    @Published var selection = 0
    /// Changes on each opening, so the search field takes focus again.
    @Published var session = 0
}

/// The floating history window. It does not activate BlueClipboard, so the app in use keeps its text cursor.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private let model: AppModel
    let state = PanelState()
    private let panel: KeyPanel
    var window: NSPanel { panel }

    init(model: AppModel, openSettings: @escaping () -> Void) {
        self.model = model
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.title = "Clipboard History"
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.contentView = NSHostingView(rootView: PanelView(
            state: state, store: model.store, monitor: model.monitor, settings: model.settings,
            choose: { [weak self] in self?.choose($0) }, openSettings: openSettings))
    }

    func toggle() { panel.isVisible ? hide() : show() }

    func show() {
        model.monitor.poll()
        state.tab = .history
        state.query = ""
        state.session += 1
        let screen = NSScreen.underMouse.visibleFrame
        panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.midY - panel.frame.height / 2 + screen.height * 0.06))
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() { panel.orderOut(nil) }
    func windowDidResignKey(_ notification: Notification) { hide() }

    private var rows: [PanelRow] { PanelRow.rows(state: state, store: model.store) }

    private func choose(_ row: PanelRow) {
        guard let clip = row.clip else { return }
        hide()
        if let slot = row.slot { model.perform { await $0.pasteSlot(slot) } }
        else { model.perform { await $0.pasteClip(clip) } }
    }

    /// Uses key codes, so the shortcuts work with every keyboard layout.
    private func handle(_ event: NSEvent) -> Bool {
        // Leave keys alone while an input method is composing text.
        if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let command = event.modifierFlags.contains(.command)
        let rows = rows
        let selected = rows.indices.contains(state.selection) ? rows[state.selection] : nil
        switch Int(event.keyCode) {
        case kVK_Escape:
            if state.query.isEmpty { hide() } else { state.query = "" }
        case kVK_DownArrow: state.selection = min(state.selection + 1, max(rows.count - 1, 0))
        case kVK_UpArrow: state.selection = max(state.selection - 1, 0)
        case kVK_Return, kVK_ANSI_KeypadEnter: if let selected { choose(selected) }
        case kVK_Tab: state.tab = state.tab == .history ? .slots : .history
        case kVK_ANSI_P where command:
            if let clip = selected?.clip, selected?.slot == nil { model.store.togglePin(clip.id) }
        case kVK_Delete where command:
            if let slot = selected?.slot { model.store.clearSlot(slot) }
            else if let clip = selected?.clip { model.store.delete(clip.id) }
            state.selection = min(state.selection, max(self.rows.count - 1, 0))
        default: return false
        }
        return true
    }
}
