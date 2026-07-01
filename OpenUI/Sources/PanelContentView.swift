import AppKit
import OpenKit
import SwiftUI

public struct PanelContentView: View {
    private enum ActionSurface {
        case collapsed
        case actions
        case aliases
    }

    @Bindable private var model: LauncherModel
    private let onOpenSettings: () -> Void

    @State private var surface: ActionSurface = .collapsed
    @State private var newAlias = ""
    @State private var commandHeld = false
    @State private var selectedAliasIndex: Int?
    @FocusState private var searchFocused: Bool
    @FocusState private var aliasFocused: Bool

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
            actionBar
            hiddenShortcuts
        }
        .frame(width: 760, height: 480)
        .onAppear { searchFocused = true }
        .onChange(of: model.searchText) { setSurface(.collapsed) }
        .onModifierKeysChanged(mask: .command) { _, new in
            commandHeld = new.contains(.command)
        }
        .onKeyPress(.upArrow) { handleArrow(-1) }
        .onKeyPress(.downArrow) { handleArrow(1) }
        .onKeyPress(.delete) { handleAliasDelete() }
        .onKeyPress(.deleteForward) { handleAliasDelete() }
    }

    private func handleArrow(_ direction: Int) -> KeyPress.Result {
        switch surface {
        case .collapsed:
            model.moveSelection(by: direction)
            return .handled
        case .aliases:
            moveAliasSelection(direction)
            return .handled
        case .actions:
            return .ignored
        }
    }

    private func handleAliasDelete() -> KeyPress.Result {
        guard surface == .aliases, let idx = selectedAliasIndex, let app = model.selection else { return .ignored }
        let before = model.aliases(for: app)
        guard before.indices.contains(idx) else { return .ignored }
        model.removeAlias(before[idx], from: app)
        let after = model.aliases(for: app)
        if after.isEmpty {
            selectedAliasIndex = nil
            aliasFocused = true
        } else {
            selectedAliasIndex = min(idx, after.count - 1)
        }
        return .handled
    }

    private func moveAliasSelection(_ direction: Int) {
        guard let app = model.selection else { return }
        let aliases = model.aliases(for: app)
        guard !aliases.isEmpty else { return }
        if direction < 0 {
            if aliasFocused {
                aliasFocused = false
                selectedAliasIndex = aliases.count - 1
            } else if let idx = selectedAliasIndex, idx > 0 {
                selectedAliasIndex = idx - 1
            }
        } else if let idx = selectedAliasIndex {
            if idx + 1 < aliases.count {
                selectedAliasIndex = idx + 1
            } else {
                selectedAliasIndex = nil
                aliasFocused = true
            }
        }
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
        // Read the alias map in the tracked body: reads inside LazyVStack row closures are
        // deferred, so they alone never register observation and rows would go stale.
        let aliasMap = model.appAliases
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Text("Results")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                    ForEach(Array(model.filteredApps.enumerated()), id: \.element.id) { index, app in
                        AppRowView(
                            app: app,
                            query: model.searchText,
                            alias: model.matchedAlias(for: app, query: model.searchText),
                            aliases: app.bundleID.flatMap { aliasMap[$0] } ?? [],
                            shortcutHint: commandHeld ? digitHint(for: index) : nil,
                            isSelected: app == model.selection
                        )
                        .id(app.id)
                        .onTapGesture { model.selection = app }
                        .simultaneousGesture(TapGesture(count: 2).onEnded { model.submit(app) })
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 84)
            }
            .onChange(of: model.selection) { _, value in
                guard let value else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(value.id, anchor: .center)
                }
            }
        }
    }

    // MARK: Bottom glass action bar

    private var actionBar: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(alignment: .bottom, spacing: 8) {
                Button { model.submitSelected() } label: {
                    HStack(spacing: 6) {
                        Text("Open Application")
                        KeyCap(symbol: "return")
                    }
                }
                .buttonStyle(.actionBar)
                .disabled(model.selection == nil)

                actionsGlass
            }
            .font(.callout)
        }
        .padding(16)
    }

    /// One persistent glass surface: the Actions capsule grows into the actions panel and the
    /// alias editor, so the glass shape itself scales and expands instead of swapping views.
    private var actionsGlass: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch surface {
            case .collapsed:
                Button { setSurface(.actions) } label: {
                    HStack(spacing: 6) {
                        Text("Actions")
                        KeyCap(text: "⌘")
                        KeyCap(text: "K")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            case .actions:
                actionsPanel
                    .transition(.scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
            case .aliases:
                aliasEditor
                    .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    @ViewBuilder private var actionsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let app = model.selection {
                Text(app.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 4)

                actionRow("Open Application", systemImage: "arrow.up.forward.app") {
                    KeyCap(symbol: "return")
                } action: {
                    setSurface(.collapsed)
                    model.submit(app)
                }
                actionRow("Reveal in Finder", systemImage: "folder") {
                    HStack(spacing: 3) {
                        KeyCap(text: "⌘")
                        KeyCap(text: "R")
                    }
                } action: {
                    setSurface(.collapsed)
                    model.revealInFinder(app)
                }
                actionRow("Aliases", systemImage: "character.cursor.ibeam") {
                    HStack(spacing: 6) {
                        let count = model.aliases(for: app).count
                        if count > 0 {
                            Text("\(count)")
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 3) {
                            KeyCap(text: "⌘")
                            KeyCap(text: "A")
                        }
                    }
                } action: {
                    setSurface(.aliases)
                }

                Divider()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)

                actionRow("Hide from Search", systemImage: "eye.slash", tint: .orange) {
                    EmptyView()
                } action: {
                    setSurface(.collapsed)
                    model.hideFromSearch(app)
                }
                .padding(.bottom, 10)
            } else {
                Text("No app selected")
                    .foregroundStyle(.secondary)
                    .padding(18)
            }
        }
        .frame(width: 300, alignment: .leading)
    }

    @ViewBuilder private var aliasEditor: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let app = model.selection {
                HStack(spacing: 6) {
                    Button { setSurface(.actions) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Text("\(app.name) Aliases")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 8)

                let aliases = model.aliases(for: app)
                if aliases.isEmpty {
                    Text("Aliases are alternate names that match this app in search.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(aliases.enumerated()), id: \.element) { index, alias in
                            HStack {
                                Text(alias)
                                Spacer()
                                Button { removeAlias(alias, from: app) } label: {
                                    Image(systemName: "xmark.circle.fill")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                            .font(.callout)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                selectedAliasIndex == index ? Color.white.opacity(0.12) : .clear,
                                in: .rect(cornerRadius: 8)
                            )
                            .contentShape(.rect(cornerRadius: 8))
                            .onTapGesture {
                                aliasFocused = false
                                selectedAliasIndex = index
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        TextField("Add alias…", text: $newAlias)
                            .textFieldStyle(.plain)
                            .focused($aliasFocused)
                            .onSubmit { addAlias(to: app) }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                Color.black.opacity(aliasFocused ? 0.32 : 0.16),
                                in: .rect(cornerRadius: 8)
                            )
                            .onTapGesture { selectedAliasIndex = nil }
                        Button("Add") { addAlias(to: app) }
                            .buttonStyle(.plain)
                            .disabled(!canAddAlias(to: app))
                    }
                    if isDuplicateAlias(newAlias, for: app) {
                        Text("Already an alias for this app")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .font(.callout)
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
            } else {
                Text("No app selected")
                    .foregroundStyle(.secondary)
                    .padding(18)
            }
        }
        .frame(width: 300, alignment: .leading)
    }

    private func actionRow(
        _ title: String,
        systemImage: String,
        tint: Color? = nil,
        @ViewBuilder trailing: () -> some View,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .frame(width: 18)
                    .foregroundStyle(tint ?? .secondary)
                Text(title)
                    .foregroundStyle(tint ?? .primary)
                Spacer()
                trailing()
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }

    private func setSurface(_ new: ActionSurface) {
        guard surface != new else { return }
        withAnimation(.bouncy(duration: 0.35)) { surface = new }
        selectedAliasIndex = nil
        switch new {
        case .aliases:
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(200))
                aliasFocused = true
            }
        case .collapsed:
            searchFocused = true
        case .actions:
            break
        }
    }

    private func normalizedAlias(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func isDuplicateAlias(_ raw: String, for app: AppEntry) -> Bool {
        let trimmed = normalizedAlias(raw)
        guard !trimmed.isEmpty else { return false }
        return model.aliases(for: app).contains(trimmed)
    }

    private func canAddAlias(to app: AppEntry) -> Bool {
        !normalizedAlias(newAlias).isEmpty && !isDuplicateAlias(newAlias, for: app)
    }

    private func addAlias(to app: AppEntry) {
        guard canAddAlias(to: app) else { return }
        model.addAlias(newAlias, to: app)
        newAlias = ""
        aliasFocused = true
    }

    private func removeAlias(_ alias: String, from app: AppEntry) {
        let aliases = model.aliases(for: app)
        model.removeAlias(alias, from: app)
        let remaining = model.aliases(for: app)
        guard let removedIndex = aliases.firstIndex(of: alias), selectedAliasIndex == removedIndex else { return }
        selectedAliasIndex = remaining.isEmpty ? nil : min(removedIndex, remaining.count - 1)
        if selectedAliasIndex == nil { aliasFocused = true }
    }

    // MARK: ⌘-digit quick launch

    /// Rows 1–9 map to ⌘1–⌘9; the tenth row takes ⌘0, matching the digit order on the keyboard.
    private func digitHint(for index: Int) -> String? {
        switch index {
        case 0...8: "\(index + 1)"
        case 9: "0"
        default: nil
        }
    }

    private func launchDigit(_ digit: Int) {
        let apps = model.filteredApps
        let index = digit == 0 ? 9 : digit - 1
        guard apps.indices.contains(index) else { return }
        model.submit(apps[index])
    }

    // MARK: Hidden keyboard shortcuts

    private var hiddenShortcuts: some View {
        Group {
            Button("Hide") {
                switch surface {
                case .aliases: setSurface(.actions)
                case .actions: setSurface(.collapsed)
                case .collapsed: model.hide()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
            Button("Settings") { onOpenSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Button("Actions") { setSurface(surface == .collapsed ? .actions : .collapsed) }
                .keyboardShortcut("k", modifiers: .command)
            if surface != .collapsed {
                Button("Aliases") { setSurface(.aliases) }
                    .keyboardShortcut("a", modifiers: .command)
            }
            Button("Reveal") { if let selection = model.selection { model.revealInFinder(selection) } }
                .keyboardShortcut("r", modifiers: .command)
            ForEach(0..<10, id: \.self) { digit in
                Button("Launch \(digit)") { launchDigit(digit) }
                    .keyboardShortcut(KeyEquivalent(Character("\(digit)")), modifiers: .command)
            }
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
