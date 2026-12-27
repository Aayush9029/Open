import AppKit
import Dependencies
import DependenciesMacros

@DependencyClient
public struct ScopeClient: Sendable {
    public var processes: @Sendable () async -> [AppEntry] = { [] }
    public var ports: @Sendable () async -> [AppEntry] = { [] }
    /// Apps that Mole can uninstall.
    public var uninstallable: @Sendable () async -> [AppEntry] = { [] }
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
            uninstallable: { await Mole.apps() },
            transcripts: { await Task.detached { PetalHistory().entries() }.value },
            network: { await NetworkLookup.facts(host: $0) },
            perform: { action, name in
                switch action {
                case let .quit(pid): ProcessList.quit(pid, name: name, isForced: false)
                case let .forceQuit(pid): ProcessList.quit(pid, name: name, isForced: true)
                case let .uninstall(name): Mole.uninstall(name)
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
        Self(processes: { [] }, ports: { [] }, uninstallable: { [] }, transcripts: { [] }, network: { _ in [] }, perform: { _, _ in })
    }
}

public extension DependencyValues {
    var scopeClient: ScopeClient {
        get { self[ScopeClient.self] }
        set { self[ScopeClient.self] = newValue }
    }
}
