import AppKit
import OpenKit
import SwiftUI

public struct PanelContentView: View {
    @Bindable private var model: LauncherModel
    private let onOpenSettings: () -> Void

    public init(model: LauncherModel, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        ZStack {
            PanelSearchLayout(
                items: model.filteredApps,
                searchText: $model.searchText,
                selection: $model.selection,
                prompt: "Search apps",
                onSubmit: { model.submit($0) },
                row: { app, isSelected in
                    AppRowView(app: app, query: model.searchText, isSelected: isSelected)
                },
                detail: { app in
                    AppDetailView(app: app, model: model)
                }
            )
            .onChange(of: model.searchText) { model.searchChanged() }
            .background(
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, state: .active, emphasized: true)
                    .ignoresSafeArea()
            )

            shortcuts
        }
        .frame(width: 720, height: 460)
    }

    private var shortcuts: some View {
        Group {
            Button("Hide") { model.hide() }
                .keyboardShortcut(.escape, modifiers: [])
            Button("Settings") { onOpenSettings() }
                .keyboardShortcut(",", modifiers: [.command])
            Button("Reveal in Finder") {
                if let selection = model.selection { model.revealInFinder(selection) }
            }
            .keyboardShortcut("r", modifiers: [.command])
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: [.command])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}
