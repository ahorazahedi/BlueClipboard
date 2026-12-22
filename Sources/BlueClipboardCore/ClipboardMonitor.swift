import AppKit

/// Watches the pasteboard. macOS has no change notification, so this polls the change count.
@MainActor
public final class ClipboardMonitor: ObservableObject {
    @Published public var isPaused = false {
        didSet { if !isPaused { lastChange = pasteboard.changeCount } } // never save what was copied while paused
    }
    private let pasteboard: NSPasteboard
    private let store: ClipStore
    private var lastChange: Int
    private var suspended = false
    private var timer: Timer?

    public init(pasteboard: NSPasteboard, store: ClipStore) {
        self.pasteboard = pasteboard
        self.store = store
        lastChange = pasteboard.changeCount
    }

    public func start() {
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func poll() {
        guard !isPaused, !suspended, pasteboard.changeCount != lastChange else { return }
        lastChange = pasteboard.changeCount
        guard let payload = PasteboardCodec.readForStorage(pasteboard) else { return }
        store.add(payload, sourceName: NSWorkspace.shared.frontmostApplication?.localizedName)
    }

    /// Saves any pending copy, then ignores changes until `resume`.
    func suspend() {
        poll()
        suspended = true
    }

    /// Changes after `changeCount` are treated as new copies by the user.
    func resume(acknowledging changeCount: Int) {
        lastChange = changeCount
        suspended = false
    }
}
