import AppKit
import KeyboardShortcuts
import OpenKit
import SwiftUI

public struct SettingsView: View {
    private enum SettingsTab: Hashable, CaseIterable {
        case general
        case commands
        case hiddenApps

        var title: String {
            switch self {
            case .general: "General"
            case .commands: "Commands"
            case .hiddenApps: "Hidden Apps"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .commands: "command"
            case .hiddenApps: "eye.slash"
            }
        }

        var fill: Color {
            switch self {
            case .general: .indigo
            case .commands: .blue
            case .hiddenApps: .pink
            }
        }
    }

    @Bindable private var model: LauncherModel
    @State private var selectedTab: SettingsTab = .general
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    public init(model: LauncherModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: sidebarSelection) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    HStack(spacing: 10) {
                        SettingsTabIcon(symbol: tab.symbol, fill: tab.fill)
                        Text(tab.title)
                    }
                    .tag(tab)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 230)
        } detail: {
            pane
                .navigationTitle(selectedTab.title)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 640, minHeight: 440)
        .onAppear {
            model.refreshLoginState()
            model.refreshMenuItemAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            model.refreshMenuItemAccess()
        }
    }

    private var sidebarSelection: Binding<SettingsTab?> {
        Binding(get: { selectedTab }, set: { selectedTab = $0 ?? selectedTab })
    }

    @ViewBuilder private var pane: some View {
        switch selectedTab {
        case .general:
            GeneralPane(model: model)
        case .commands:
            CommandsPane(model: model)
        case .hiddenApps:
            HiddenAppsPane(model: model)
        }
    }
}

private struct SettingsTabIcon: View {
    let symbol: String
    let fill: Color
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size / 3, style: .continuous)
                .fill(fill.gradient)
            Image(systemName: symbol)
                .symbolVariant(.fill)
                .foregroundStyle(.white)
                .font(.system(size: size * 0.55, weight: .semibold))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @Bindable var model: LauncherModel

    var body: some View {
        Form {
            Section("Shortcut") {
                KeyboardShortcuts.Recorder("Toggle Open", name: .toggleOpen)
                Text("Press from anywhere to open the launcher.")
                    .settingDescription()
            }

            Section("Behavior") {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Toggle("Include system apps", isOn: Binding(
                    get: { model.includeSystemApps },
                    set: { model.setIncludeSystemApps($0) }
                ))
            }

            Section("Menu items") {
                if model.canSearchMenuItems {
                    LabeledContent("Accessibility access", value: "Allowed")
                } else {
                    LabeledContent("Accessibility access") {
                        Button("Allow…") { model.requestMenuItemAccess() }
                    }
                }
                Text("Search and run menu bar commands of the app you’re using.")
                    .settingDescription()
            }

            Section("Clipboard") {
                Toggle("Keep clipboard history", isOn: Binding(
                    get: { model.keepsClipboardHistory },
                    set: { model.setKeepsClipboardHistory($0) }
                ))
                Button("Clear History", role: .destructive) { model.clearClipboardHistory() }
                    .disabled(!model.keepsClipboardHistory)
                Text("Keeps text you copy in any app for 7 days, on this Mac only. Items that password managers mark as private are skipped. Turning this off deletes the history.")
                    .settingDescription()
            }

            Section("Index") {
                LabeledContent("Indexed apps") {
                    Text("\(model.appIndex.count)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Button("Rebuild Index") { Task { await model.reindex() } }
                    .disabled(model.isReindexing)
            }

            Section {
                Button("Quit Open", role: .destructive) { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Commands

private struct CommandsPane: View {
    let model: LauncherModel

    var body: some View {
        let disabled = model.disabledCommandGroups
        Form {
            Section {
                ForEach(model.availableCommandGroups, id: \.self) { group in
                    Toggle(isOn: Binding(
                        get: { !disabled.contains(group.rawValue) },
                        set: { model.setCommandGroup(group, isEnabled: $0) }
                    )) {
                        Label {
                            Text(group.title)
                            Text(group.summary).settingDescription()
                        } icon: {
                            AppIconView(url: group.iconURL).frame(width: 26, height: 26)
                        }
                    }
                }
            } footer: {
                Text("Petal and CleanShot X appear when they’re installed.")
                    .settingDescription()
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Hidden Apps

private struct HiddenAppsPane: View {
    @Bindable var model: LauncherModel

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 12)]

    var body: some View {
        let hidden = model.hiddenAppEntries
        Group {
            if hidden.isEmpty {
                ContentUnavailableView(
                    "No Hidden Apps",
                    systemImage: "eye.slash",
                    description: Text("Hide an app from the launcher's actions menu (⌘K) and it will appear here.")
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(hidden) { app in
                            HiddenAppCell(app: app) {
                                withAnimation(.snappy(duration: 0.2)) {
                                    if let bundleID = app.bundleID { model.unhide(bundleID) }
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
    }
}

private struct HiddenAppCell: View {
    let app: AppEntry
    let unhide: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: unhide) {
            VStack(spacing: 8) {
                AppIconView(url: app.iconURL)
                    .frame(width: 48, height: 48)
                    .grayscale(hovering ? 0 : 1)
                    .opacity(hovering ? 1 : 0.7)
                Text(hovering ? "Unhide" : app.name)
                    .font(.caption)
                    .foregroundStyle(hovering ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .background(
                .quaternary.opacity(hovering ? 0.6 : 0.3),
                in: .rect(cornerRadius: 12)
            )
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Click to unhide \(app.name)")
    }
}

// MARK: - Helpers

private extension View {
    func settingDescription() -> some View {
        font(.caption)
            .foregroundStyle(.secondary)
    }
}

#if DEBUG
#Preview("Settings") {
    SettingsView(model: .preview())
        .frame(width: 720, height: 520)
}
#endif
