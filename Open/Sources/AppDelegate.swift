import AppKit
import Darwin
import Dependencies
import KeyboardShortcuts
import OpenKit
import OpenUI
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var bootstrapModel: LauncherModel?

    private var model: LauncherModel?
    @Dependency(\.windowClient) private var windowClient

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let model = Self.bootstrapModel ?? LauncherModel()
        self.model = model

        let content = NSHostingView(rootView: PanelContentView(model: model, onOpenSettings: { [weak self] in
            self?.showSettings(model: model)
        }))
        content.setFrameSize(NSSize(width: 760, height: 480))

        windowClient.createPanel(content)
        windowClient.setResignHandler { [weak model] in
            model?.panelDidClose()
        }

        KeyboardShortcuts.onKeyDown(for: .toggleOpen) { [weak model] in
            Task { @MainActor in model?.toggle() }
        }

        Task {
            await model.task()
            await IconCache.shared.prewarm(model.filteredApps + model.commands + model.settingsIndex.filter { $0.setting?.isPane == true })
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { model?.open($0) }
    }

    private func showSettings(model: LauncherModel) {
        let content = NSHostingView(rootView: SettingsView(model: model))
        windowClient.showSettings(content)
    }
}

final class SingleInstanceLock: @unchecked Sendable {
    static let shared = SingleInstanceLock()

    private var fileDescriptor: Int32 = -1
    private let lockPath = "\(NSTemporaryDirectory())art.aayush.Open.lock"

    private init() {}

    func acquire() -> Bool {
        if fileDescriptor != -1 { return true }
        let descriptor = open(lockPath, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor != -1 else { return false }
        if flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            close(descriptor)
            return false
        }
        fileDescriptor = descriptor
        return true
    }
}
