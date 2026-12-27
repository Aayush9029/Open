import AppKit
import Dependencies
import DependenciesMacros
import Foundation

@DependencyClient
public struct AppLauncherClient: Sendable {
    public var launch: @Sendable (_ app: AppEntry) async -> Void
    public var revealInFinder: @Sendable (_ url: URL) -> Void
    public var isRunning: @Sendable (_ bundleID: String) -> Bool = { _ in false }
}

extension AppLauncherClient: DependencyKey {
    public static var liveValue: Self {
        Self(
            launch: { app in
                await MainActor.run {
                    if app.setting != nil || app.isFolder {
                        NSWorkspace.shared.open(app.url)
                        return
                    }
                    // Finder is always running, and only a new open request gives it a window.
                    if app.url != AppEntry.finderURL, let bundleID = app.bundleID,
                       let existing = NSRunningApplication
                           .runningApplications(withBundleIdentifier: bundleID).first {
                        existing.activate()
                        return
                    }
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    NSWorkspace.shared.openApplication(
                        at: app.url,
                        configuration: configuration,
                        completionHandler: nil
                    )
                }
            },
            revealInFinder: { url in
                NSWorkspace.shared.activateFileViewerSelecting([url])
            },
            isRunning: { bundleID in
                !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
            }
        )
    }
}

extension AppLauncherClient: TestDependencyKey {
    public static var testValue: Self { Self() }
}

public extension DependencyValues {
    var appLauncherClient: AppLauncherClient {
        get { self[AppLauncherClient.self] }
        set { self[AppLauncherClient.self] = newValue }
    }
}
