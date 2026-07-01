import Dependencies
import DependenciesMacros
import Foundation
import ServiceManagement

@DependencyClient
public struct LoginItemClient: Sendable {
    public var isEnabled: @Sendable () -> Bool = { false }
    public var setEnabled: @Sendable (_ enabled: Bool) throws -> Void
}

extension LoginItemClient: DependencyKey {
    public static var liveValue: Self {
        Self(
            isEnabled: { SMAppService.mainApp.status == .enabled },
            setEnabled: { enabled in
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            }
        )
    }
}

extension LoginItemClient: TestDependencyKey {
    public static var testValue: Self { Self() }
}

public extension DependencyValues {
    var loginItemClient: LoginItemClient {
        get { self[LoginItemClient.self] }
        set { self[LoginItemClient.self] = newValue }
    }
}
