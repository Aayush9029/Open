import AppKit
import Dependencies
import DependenciesMacros

@DependencyClient
public struct ScopeClient: Sendable {
    public var processes: @Sendable () async -> [AppEntry] = { [] }
    public var ports: @Sendable () async -> [AppEntry] = { [] }
    public var symbols: @Sendable () async -> [AppEntry] = { [] }
    public var transcripts: @Sendable () async -> [AppEntry] = { [] }
    /// Facts about an address or host name, or about this Mac's own address.
    public var network: @Sendable (_ host: String?) async -> [AppEntry] = { _ in [] }
    public var perform: @MainActor @Sendable (_ action: ScopeItem.Action, _ name: String) async -> Void
}

extension ScopeClient: DependencyKey {
    public static var liveValue: Self {
        Self(
            processes: { await ProcessList.scan() },
            ports: { await PortList.scan() },
            symbols: { await Task.detached { SymbolIndexer.scan() }.value },
            transcripts: { await Task.detached { PetalHistory().entries() }.value },
            network: { await NetworkLookup.facts(host: $0) },
            perform: { action, name in
                switch action {
                case let .quit(pid): ProcessList.quit(pid, name: name, isForced: false)
                case let .forceQuit(pid): ProcessList.quit(pid, name: name, isForced: true)
                case let .trash(url): await moveToTrash(url, name: name)
                case let .open(url): NSWorkspace.shared.open(url)
                case let .copy(text): HUD.copy(text)
                }
            }
        )
    }
}

extension ScopeClient: TestDependencyKey {
    public static var testValue: Self { Self() }

    public static var noop: Self {
        Self(processes: { [] }, ports: { [] }, symbols: { [] }, transcripts: { [] }, network: { _ in [] }, perform: { _, _ in })
    }
}

public extension DependencyValues {
    var scopeClient: ScopeClient {
        get { self[ScopeClient.self] }
        set { self[ScopeClient.self] = newValue }
    }
}

@MainActor
private func moveToTrash(_ url: URL, name: String) async {
    do {
        try await NSWorkspace.shared.recycle([url])
        HUD.show("Moved \(name) to the Trash", symbol: "trash.fill")
    } catch {
        HUD.show("Couldn’t uninstall \(name)", symbol: "exclamationmark.triangle.fill")
    }
}
