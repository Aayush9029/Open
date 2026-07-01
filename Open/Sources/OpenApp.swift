import AppKit
import Dependencies
import OpenKit
import SwiftUI

@main
@MainActor
struct OpenApp: App {
    @State private var model: LauncherModel
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        let model = LauncherModel()
        _model = State(initialValue: model)
        AppDelegate.bootstrapModel = model

        guard SingleInstanceLock.shared.acquire() else {
            exit(0)
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        prepareDependencies { _ in }
    }

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
