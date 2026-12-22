import AppKit

/// Presses Copy and Paste in the frontmost app.
@MainActor
public protocol KeySending {
    var isAllowed: Bool { get }
    /// Waits until the user lets go of the hotkey's modifiers. Returns false on timeout.
    func waitForModifierRelease() async -> Bool
    func sendCopy()
    func sendPaste()
}

public enum TransferResult: Equatable {
    case copied(slot: Int)
    case pasted
    case copiedOnly
    case needsAccessibility
    case slotEmpty(Int)
    case nothingCopied
    case protectedContent
    case keysHeld
    case clipboardBlocked
    case failed
}

/// Moves clips between the pasteboard, the slots and the frontmost app, one operation at a time.
@MainActor
public final class TransferEngine {
    public struct Timing {
        public var copyTimeout = 1.2
        public var pollInterval = 0.03
        /// Time given to the target app to read the pasteboard before it is restored.
        public var restoreDelay = 0.6
        public var concealedLifetime = 90.0
        public init() {}
    }

    private let pasteboard: NSPasteboard
    private let monitor: ClipboardMonitor
    private let store: ClipStore
    private let keys: KeySending
    private let timing: Timing
    private let keepsMainClipboard: () -> Bool
    private var tail: Task<TransferResult, Never>?

    public init(pasteboard: NSPasteboard, monitor: ClipboardMonitor, store: ClipStore, keys: KeySending,
                timing: Timing = Timing(), keepsMainClipboard: @escaping () -> Bool) {
        self.pasteboard = pasteboard
        self.monitor = monitor
        self.store = store
        self.keys = keys
        self.timing = timing
        self.keepsMainClipboard = keepsMainClipboard
    }

    /// Copies the selection of the frontmost app into a slot.
    public func copyToSlot(_ number: Int) async -> TransferResult { await enqueue { await self.runCopy(number) } }

    public func pasteSlot(_ number: Int) async -> TransferResult { await enqueue { await self.runPasteSlot(number) } }

    /// Puts a clip on the normal clipboard, then pastes it. Without Accessibility access it only copies.
    public func pasteClip(_ clip: Clip) async -> TransferResult { await enqueue { await self.runPasteClip(clip) } }

    private func enqueue(_ work: @escaping @MainActor () async -> TransferResult) async -> TransferResult {
        let previous = tail
        let task = Task { @MainActor in
            _ = await previous?.value
            return await work()
        }
        tail = task
        return await task.value
    }

    private func runCopy(_ number: Int) async -> TransferResult {
        guard keys.isAllowed else { return .needsAccessibility }
        guard await keys.waitForModifierRelease() else { return .keysHeld }
        monitor.suspend()
        let before = pasteboard.changeCount
        let saved = PasteboardCodec.snapshot(pasteboard)
        if PasteboardCodec.isUnreadable(saved, from: pasteboard) {
            monitor.resume(acknowledging: before)
            return .clipboardBlocked
        }
        let keep = keepsMainClipboard()
        let source = NSWorkspace.shared.frontmostApplication?.localizedName

        keys.sendCopy()
        guard let copied = await waitForCopy(after: before) else {
            // Something may still have cleared the clipboard without adding content.
            if pasteboard.changeCount != before && (pasteboard.types ?? []).isEmpty { restore(saved) }
            monitor.resume(acknowledging: pasteboard.changeCount)
            return .nothingCopied
        }

        let isProtected = PasteboardCodec.isProtected(pasteboard)
        let payload = PasteboardCodec.readForStorage(pasteboard)
        let stored = payload.flatMap { store.setSlot(number, payload: $0, sourceName: source) }

        if keep {
            if pasteboard.changeCount == copied { restore(saved) }
            else { monitor.resume(acknowledging: copied) }
        } else {
            monitor.resume(acknowledging: before) // it is now a normal copy, so history keeps it too
        }
        if stored != nil { return .copied(slot: number) }
        return isProtected ? .protectedContent : .failed
    }

    private func runPasteSlot(_ number: Int) async -> TransferResult {
        guard let clip = store.slots[number] else { return .slotEmpty(number) }
        guard keys.isAllowed else { return .needsAccessibility }
        guard let payload = store.payload(for: clip) else { return .failed }
        guard await keys.waitForModifierRelease() else { return .keysHeld }
        monitor.suspend()
        let keep = keepsMainClipboard()
        let saved = keep ? PasteboardCodec.snapshot(pasteboard) : nil
        if let saved, PasteboardCodec.isUnreadable(saved, from: pasteboard) {
            monitor.resume(acknowledging: pasteboard.changeCount)
            return .clipboardBlocked
        }
        let written = PasteboardCodec.write(payload, to: pasteboard, markTransient: keep)
        keys.sendPaste()
        guard let saved else {
            monitor.resume(acknowledging: written)
            return .pasted
        }
        await sleep(timing.restoreDelay)
        // Restore only if nobody copied anything newer in the meantime.
        if pasteboard.changeCount == written { restore(saved) }
        else { monitor.resume(acknowledging: written) }
        return .pasted
    }

    private func runPasteClip(_ clip: Clip) async -> TransferResult {
        guard let payload = store.payload(for: clip) else { return .failed }
        monitor.suspend()
        monitor.resume(acknowledging: PasteboardCodec.write(payload, to: pasteboard))
        guard keys.isAllowed else { return .copiedOnly }
        guard await keys.waitForModifierRelease() else { return .copiedOnly }
        keys.sendPaste()
        // Keep the clip in place until the target app has read it.
        await sleep(timing.restoreDelay / 2)
        return .pasted
    }

    /// Returns the change count once new content has arrived and stopped changing.
    private func waitForCopy(after before: Int) async -> Int? {
        let deadline = Date().addingTimeInterval(timing.copyTimeout)
        var candidate: Int?
        while Date() < deadline {
            await sleep(timing.pollInterval)
            let count = pasteboard.changeCount
            guard count != before, !(pasteboard.types ?? []).isEmpty else { continue }
            if candidate == count { return count }
            candidate = count
        }
        return nil
    }

    private func restore(_ saved: ClipPayload) {
        let count = PasteboardCodec.write(saved, to: pasteboard)
        monitor.resume(acknowledging: count)
        guard PasteboardCodec.isConcealed(saved) else { return }
        // Restoring a password stops the password manager from clearing it, so clear it here instead.
        Task { @MainActor [pasteboard, timing] in
            try? await Task.sleep(for: .seconds(timing.concealedLifetime))
            if pasteboard.changeCount == count { pasteboard.clearContents() }
        }
    }

    private func sleep(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}
