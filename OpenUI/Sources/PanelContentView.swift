import AppKit
import OpenKit
import SwiftUI

public struct PanelContentView: View {
    @Bindable private var model: LauncherModel
    private let onOpenSettings: () -> Void

    @State private var showingActions = false
    @State private var newAlias = ""
    @FocusState private var searchFocused: Bool

    public init(model: LauncherModel, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                searchHeader
                Divider().opacity(0.5)
                resultsList
            }
            actionCapsule
            hiddenShortcuts
        }
        .frame(width: 760, height: 480)
        .background(
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, state: .active, emphasized: true)
                .ignoresSafeArea()
        )
        .onAppear { searchFocused = true }
        .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
        .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
    }

    // MARK: Search header

    private var searchHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
            TextField("Search apps", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .regular))
                .focused($searchFocused)
                .onSubmit { model.submitSelected() }
                .onChange(of: model.searchText) { model.searchChanged() }
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape").font(.system(size: 16))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
    }

    // MARK: Results list

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Text("Results")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                    ForEach(model.filteredApps) { app in
                        AppRowView(
                            app: app,
                            query: model.searchText,
                            alias: model.matchedAlias(for: app, query: model.searchText),
                            isSelected: app == model.selection
                        )
                        .id(app.id)
                        .onTapGesture { model.selection = app }
                        .simultaneousGesture(TapGesture(count: 2).onEnded { model.submit(app) })
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 68)
            }
            .onChange(of: model.selection) { _, value in
                guard let value else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(value.id, anchor: .center)
                }
            }
        }
    }

    // MARK: Floating glass action capsule

    private var actionCapsule: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                Button { model.submitSelected() } label: {
                    HStack(spacing: 6) {
                        Text("Open Application")
                        KeyCap(symbol: "return")
                    }
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.glass)
                .disabled(model.selection == nil)

                Button { showingActions.toggle() } label: {
                    HStack(spacing: 6) {
                        Text("Actions")
                        KeyCap(text: "⌘")
                        KeyCap(text: "K")
                    }
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.glass)
                .popover(isPresented: $showingActions, arrowEdge: .bottom) { actionsPopover }
            }
            .font(.callout)
            .padding(6)
        }
        .padding(16)
    }

    private var actionsPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let app = model.selection {
                Text(app.name).font(.headline)
                Button { model.revealInFinder(app); showingActions = false } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                .buttonStyle(.plain)

                Divider()

                Text("ALIASES").font(.caption2).foregroundStyle(.secondary)
                let aliases = model.aliases(for: app)
                if aliases.isEmpty {
                    Text("No aliases yet — type one below to make this app easy to find.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(aliases, id: \.self) { alias in
                        HStack {
                            Text(alias)
                            Spacer()
                            Button { model.removeAlias(alias, from: app) } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                }
                HStack {
                    TextField("Add alias…", text: $newAlias)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { addAlias(to: app) }
                    Button("Add") { addAlias(to: app) }
                        .disabled(newAlias.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } else {
                Text("No app selected").foregroundStyle(.secondary)
            }
            Divider()
            Button(role: .destructive) { NSApp.terminate(nil) } label: {
                Label("Quit Open", systemImage: "power")
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(width: 300)
    }

    private func addAlias(to app: AppEntry) {
        model.addAlias(newAlias, to: app)
        newAlias = ""
    }

    // MARK: Hidden keyboard shortcuts

    private var hiddenShortcuts: some View {
        Group {
            Button("Hide") { model.hide() }
                .keyboardShortcut(.escape, modifiers: [])
            Button("Settings") { onOpenSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Button("Actions") { showingActions.toggle() }
                .keyboardShortcut("k", modifiers: .command)
            Button("Reveal") { if let selection = model.selection { model.revealInFinder(selection) } }
                .keyboardShortcut("r", modifiers: .command)
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

#if DEBUG
#Preview("Panel") {
    PanelContentView(model: .preview(), onOpenSettings: {})
}

#Preview("Panel — searching") {
    PanelContentView(model: .preview(searchText: "saf"), onOpenSettings: {})
}
#endif
