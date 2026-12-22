import AppKit
import SwiftUI

/// Short message near the bottom of the screen. It never takes focus or clicks.
@MainActor
final class Toast {
    private var panel: NSPanel?
    var window: NSWindow? { panel }
    private var hideTask: Task<Void, Never>?

    func show(_ message: String, symbol: String) {
        hideTask?.cancel()
        panel?.orderOut(nil)
        let view = NSHostingView(rootView: Label(message, systemImage: symbol)
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glassSurface(Capsule())
            .fixedSize().padding(24))
        let size = view.fittingSize
        let screen = NSScreen.underMouse.visibleFrame
        let panel = NSPanel(contentRect: NSRect(x: screen.midX - size.width / 2, y: screen.minY + 66, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.orderFrontRegardless()
        self.panel = panel
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { self?.panel?.orderOut(nil) }
        }
    }
}

extension NSScreen {
    static var underMouse: NSScreen {
        screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main ?? screens[0]
    }
}
