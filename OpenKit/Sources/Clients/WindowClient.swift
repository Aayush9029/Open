import AppKit
import Darwin
import Dependencies
import DependenciesMacros

@DependencyClient
public struct WindowClient: Sendable {
    public var createPanel: @MainActor @Sendable (_ content: NSView) -> Void
    public var isVisible: @MainActor @Sendable () -> Bool = { false }
    public var show: @MainActor @Sendable () -> Void
    public var hide: @MainActor @Sendable () -> Void
    public var reposition: @MainActor @Sendable () -> Void
    public var setResignHandler: @MainActor @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void
    public var showSettings: @MainActor @Sendable (_ content: NSView) -> Void
}

extension WindowClient: DependencyKey {
    public static var liveValue: WindowClient {
        WindowClient(
            createPanel: { content in PanelHost.shared.createPanel(content) },
            isVisible: { PanelHost.shared.panel?.isVisible ?? false },
            show: { PanelHost.shared.show() },
            hide: { PanelHost.shared.hide() },
            reposition: { PanelHost.shared.reposition() },
            setResignHandler: { handler in PanelHost.shared.onResign = handler },
            showSettings: { content in PanelHost.shared.showSettings(content) }
        )
    }
}

extension WindowClient: TestDependencyKey {
    public static var testValue: Self { Self() }

    public static let noop = WindowClient(
        createPanel: { _ in },
        isVisible: { false },
        show: {},
        hide: {},
        reposition: {},
        setResignHandler: { _ in },
        showSettings: { _ in }
    )
}

public extension DependencyValues {
    var windowClient: WindowClient {
        get { self[WindowClient.self] }
        set { self[WindowClient.self] = newValue }
    }
}

private final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
private final class PanelHost: NSObject, NSWindowDelegate {
    static let shared = PanelHost()

    var panel: NSPanel?
    var settingsWindow: NSWindow?
    var onResign: (@MainActor @Sendable () -> Void)?

    private let panelSize = NSSize(width: 760, height: 480)
    private var isHiding = false
    private var needsCloseCleanup = false

    // AppKit handles focus and may delay window removal by several frames. Ask WindowServer
    // to remove our panel immediately when SkyLight is available.
    private static let fastOrderOut: ((Int32) -> Void)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let cidSym = dlsym(handle, "SLSMainConnectionID"),
              let orderSym = dlsym(handle, "SLSOrderWindow") else { return nil }
        let connection = unsafeBitCast(cidSym, to: (@convention(c) () -> Int32).self)
        let orderWindow = unsafeBitCast(orderSym, to: (@convention(c) (Int32, Int32, Int32, Int32) -> Int32).self)
        return { wid in _ = orderWindow(connection(), wid, 0, 0) }
    }()

    func createPanel(_ content: NSView) {
        let panel = LauncherPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.fullScreenAuxiliary, .stationary, .canJoinAllSpaces]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .none

        content.wantsLayer = true
        content.layer?.cornerRadius = 20
        content.layer?.masksToBounds = true

        let glass = NSGlassEffectView()
        glass.contentView = content
        glass.cornerRadius = 20
        // Clip the glass rim and its legibility backing to the rounded shape,
        // otherwise a square-cornered plate peeks out at the window corners.
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 20
        glass.layer?.masksToBounds = true
        panel.hasShadow = true
        panel.contentView = glass
        panel.delegate = self
        self.panel = panel
    }

    func show() {
        finishClosing()
        reposition()
        panel?.makeKeyAndOrderFront(nil)
        panel?.invalidateShadow()
    }

    func hide() {
        guard let panel, panel.isVisible, !isHiding else { return }
        isHiding = true
        defer { isHiding = false }
        let number = panel.windowNumber
        panel.orderOut(nil)
        if number > 0, !panel.isVisible, let id = Int32(exactly: number) {
            Self.fastOrderOut?(id)
        }
    }

    func reposition() {
        guard let panel, let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.minY + visible.height * 0.62 - size.height / 2
        )
        if panel.frame.origin != origin {
            panel.setFrameOrigin(origin)
        }
    }

    func showSettings(_ content: NSView) {
        if let settingsWindow {
            settingsWindow.contentView = content
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.contentView = content
        window.center()
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel else { return }
        hide()
        needsCloseCleanup = true
        DispatchQueue.main.async { [weak self] in self?.finishClosing() }
    }

    // A second hot key can arrive before the deferred reset. Finish it before accepting new input.
    private func finishClosing() {
        guard needsCloseCleanup, panel?.isVisible == false else { return }
        needsCloseCleanup = false
        onResign?()
        panel?.layoutIfNeeded()
    }
}
