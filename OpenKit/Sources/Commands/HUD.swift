import AppKit

/// A short message near the bottom of the screen, for commands whose result is otherwise invisible.
@MainActor
enum HUD {
    private static var window: NSPanel?
    private static var dismissal: Task<Void, Never>?

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        show("Copied \(text.count > 40 ? "to Clipboard" : text)", symbol: "checkmark")
    }

    static func show(_ message: String, symbol: String, color: NSColor? = nil) {
        dismissal?.cancel()
        window?.close()
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = color ?? .labelColor
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 11, left: 18, bottom: 11, right: 18)
        let glass = NSGlassEffectView()
        glass.contentView = stack
        let size = stack.fittingSize
        glass.cornerRadius = size.height / 2

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = glass
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 90))
        }
        panel.orderFrontRegardless()
        window = panel
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [.announcement: message])
        dismissal = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            panel.close()
        }
    }
}
