import AppKit
import KeyboardShortcuts
import OpenKit
import SwiftUI

public struct SettingsView: View {
    @Bindable private var model: LauncherModel

    public init(model: LauncherModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section("Shortcut") {
                KeyboardShortcuts.Recorder("Toggle Open", name: .toggleOpen)
            }
            Section("General") {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Toggle("Include system apps", isOn: Binding(
                    get: { model.includeSystemApps },
                    set: { model.setIncludeSystemApps($0) }
                ))
            }
            Section {
                Button("Rebuild index") { Task { await model.reindex() } }
                Button("Quit Open", role: .destructive) { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 320)
        .onAppear { model.refreshLoginState() }
    }
}

#if DEBUG
#Preview("Settings") {
    SettingsView(model: .preview())
}
#endif
