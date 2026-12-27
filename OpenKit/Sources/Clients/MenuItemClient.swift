import AppKit
import ApplicationServices
import Dependencies
import DependenciesMacros

@DependencyClient
public struct MenuItemClient: Sendable {
    public var isTrusted: @Sendable () -> Bool = { false }
    /// Shows the system prompt that leads to the Accessibility settings.
    public var requestAccess: @Sendable () -> Void
    /// Menu items of the app that owns the menu bar, in menu order.
    public var scan: @Sendable () async -> [AppEntry] = { [] }
    public var perform: @Sendable (_ id: AppEntry.ID) async -> Void
}

extension MenuItemClient: DependencyKey {
    public static var liveValue: Self {
        Self(
            isTrusted: { AXIsProcessTrusted() },
            requestAccess: { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) },
            scan: {
                guard AXIsProcessTrusted(),
                      let app = NSWorkspace.shared.menuBarOwningApplication ?? NSWorkspace.shared.frontmostApplication,
                      app.processIdentifier != getpid() else { return [] }
                return await MenuScanner.shared.scan(app)
            },
            perform: { id in await MenuScanner.shared.perform(id) }
        )
    }
}

extension MenuItemClient: TestDependencyKey {
    public static var testValue: Self { Self() }

    public static var noop: Self {
        Self(isTrusted: { false }, requestAccess: {}, scan: { [] }, perform: { _ in })
    }
}

public extension DependencyValues {
    var menuItemClient: MenuItemClient {
        get { self[MenuItemClient.self] }
        set { self[MenuItemClient.self] = newValue }
    }
}

/// Reads another app's menu bar through Accessibility. Every read is a round trip to that app, so
/// this stays off the main thread and stops at a limit instead of waiting on a slow app.
public actor MenuScanner {
    public static let shared = MenuScanner()

    private static let maximumItems = 1500
    private static let maximumDepth = 4
    private static let timeLimit = Duration.seconds(2)
    private static let attributes = [
        kAXTitleAttribute, kAXEnabledAttribute, kAXChildrenAttribute,
        kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute,
    ]

    private var elements: [AppEntry.ID: AXUIElement] = [:]

    public func scan(_ app: NSRunningApplication) -> [AppEntry] {
        elements = [:]
        guard let name = app.localizedName, let url = app.bundleURL ?? app.executableURL else { return [] }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        var menuBar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXMenuBarAttribute as CFString, &menuBar) == .success,
              let menuBar, CFGetTypeID(menuBar) == AXUIElementGetTypeID() else { return [] }

        let context = Context(
            appName: name, appURL: url, prefix: "menu:\(app.bundleIdentifier ?? url.path)",
            deadline: .now.advanced(by: Self.timeLimit)
        )
        var entries: [AppEntry] = []
        // The first menu is the Apple menu, which is the same in every app.
        for menu in read(menuBar as! AXUIElement).children.dropFirst() {
            let node = read(menu)
            guard let title = node.title else { continue }
            collect(node, path: [title], context: context, into: &entries)
        }
        return entries
    }

    public func perform(_ id: AppEntry.ID) {
        guard let element = elements[id] else { return }
        AXUIElementPerformAction(element, kAXPressAction as CFString)
    }

    private struct Context {
        let appName: String
        let appURL: URL
        let prefix: String
        let deadline: ContinuousClock.Instant
    }

    private struct Node {
        var title: String?
        var isEnabled = true
        var children: [AXUIElement] = []
        var shortcut: String?
    }

    private func collect(_ parent: Node, path: [String], context: Context, into entries: inout [AppEntry]) {
        guard path.count <= Self.maximumDepth, let menu = parent.children.first else { return }
        for element in read(menu).children {
            guard entries.count < Self.maximumItems, ContinuousClock.now < context.deadline else { return }
            let node = read(element)
            guard let title = node.title, !title.isEmpty, node.isEnabled else { continue }
            if !node.children.isEmpty {
                if title != "Services" { collect(node, path: path + [title], context: context, into: &entries) }
                continue
            }
            let id = AppEntry.ID(rawValue: ([context.prefix] + path + [title]).joined(separator: "/"))
            guard elements[id] == nil else { continue }
            elements[id] = element
            entries.append(AppEntry(
                id: id, name: title, bundleID: id.rawValue, url: context.appURL, version: nil,
                menuItem: .init(appName: context.appName, path: path, shortcut: node.shortcut)
            ))
        }
    }

    private func read(_ element: AXUIElement) -> Node {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, Self.attributes as CFArray, [], &result) == .success,
              let values = result as? [AnyObject], values.count == 5 else { return Node() }
        var node = Node()
        node.title = values[0] as? String
        node.isEnabled = values[1] as? Bool ?? true
        node.children = values[2] as? [AXUIElement] ?? []
        if let key = values[3] as? String, let scalar = key.unicodeScalars.first, scalar.value > 0x20, scalar.value != 0x7F {
            node.shortcut = Self.modifiers(values[4] as? Int ?? 0) + key
        }
        return node
    }

    /// Accessibility reports shift, option and control as bits, and a fourth bit for "no command".
    static func modifiers(_ mask: Int) -> String {
        (mask & 4 != 0 ? "⌃" : "") + (mask & 2 != 0 ? "⌥" : "") + (mask & 1 != 0 ? "⇧" : "") + (mask & 8 != 0 ? "" : "⌘")
    }
}
