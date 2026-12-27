import AppKit
import OpenKit
import SwiftUI

public struct PanelContentView: View {
    private let model: LauncherModel
    private let onOpenSettings: () -> Void

    @State private var surface: ActionSurface = .collapsed
    @State private var newAlias = ""
    @State private var showCommandDigitHints = false
    @State private var commandDigitHintTask: Task<Void, Never>?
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
                SearchHeaderView(
                    model: model,
                    isFocused: $searchFocused,
                    onSubmit: { model.submitSelected() },
                    onMove: { handleArrow($0) == .handled },
                    onDelete: { handleAliasDelete() == .handled }
                )
                Divider().opacity(0.5)
                NextEventRow(model: model)
                ResultsTable(model: model, showsShortcutHints: showCommandDigitHints)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider().opacity(0.5)
                Color.clear.frame(height: PanelMetrics.footerHeight)
            }
            actionBar
            hiddenShortcuts
        }
        .frame(width: PanelMetrics.size.width, height: PanelMetrics.size.height)
        .onAppear { searchFocused = true }
        .background {
            if surface != .collapsed {
                SearchTextObserver(model: model) { setSurface(.collapsed) }
            }
        }
        .onModifierKeysChanged(mask: .command) { _, new in
            setCommandDigitHintsArmed(new.contains(.command))
        }
        .onKeyPress(.upArrow) { handleArrow(-1) }
        .onKeyPress(.downArrow) { handleArrow(1) }
        .onKeyPress(.delete) { handleAliasDelete() }
        .onKeyPress(.deleteForward) { handleAliasDelete() }
    }

    private func handleArrow(_ direction: Int) -> KeyPress.Result {
        switch surface {
        case .collapsed:
            model.moveSelection(rows: direction)
            return .handled
        case .aliases:
            moveAliasSelection(direction)
            return .handled
        case .actions:
            return .ignored
        }
    }

    private func handleAliasDelete() -> KeyPress.Result {
        if surface == .collapsed, model.searchText.isEmpty, model.leaveScope() { return .handled }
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

    // MARK: Bottom glass action bar

    private var actionBar: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(alignment: .bottom, spacing: PanelMetrics.edge) {
                OpenSelectedButton(model: model)

                actionsGlass
            }
            .font(.callout)
        }
        .padding(PanelMetrics.edge)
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
                        KeyChord("⌘", "K")
                    }
                    .padding(.horizontal, 14)
                    .frame(height: PanelMetrics.buttonHeight)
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

                ActionRow(app.primaryAction.menuTitle, systemImage: "arrow.up.forward.app", action: {
                    setSurface(.collapsed)
                    model.submit(app)
                }) {
                    KeyCap(symbol: "return")
                }
                if model.scope == .processes {
                    ActionRow(model.processSort == .cpu ? "Sort by Memory" : "Sort by CPU", systemImage: "arrow.up.arrow.down", action: {
                        setSurface(.collapsed)
                        model.toggleProcessSort()
                    }) {
                        KeyChord("⌘", "S")
                    }
                }
                if app.isApp {
                    ActionRow("Reveal in Finder", systemImage: "folder", action: {
                        setSurface(.collapsed)
                        model.revealInFinder(app)
                    }) {
                        KeyChord("⌘", "R")
                    }
                }
                if app.bundleID != nil {
                    ActionRow("Aliases", systemImage: "character.cursor.ibeam", action: {
                        setSurface(.aliases)
                    }) {
                        HStack(spacing: 6) {
                            let count = model.aliases(for: app).count
                            if count > 0 {
                                Text("\(count)")
                                    .foregroundStyle(.secondary)
                            }
                            KeyChord("⌘", "A")
                        }
                    }
                }

                if app.menuItem == nil, app.bundleID != nil {
                    Divider()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)

                    ActionRow("Hide from Search", systemImage: "eye.slash", tint: .orange, action: {
                        setSurface(.collapsed)
                        model.hideFromSearch(app)
                    }) {
                        KeyChord("⇧", "⌘", "H")
                    }
                }
                Color.clear.frame(height: 10)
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

    private func setCommandDigitHintsArmed(_ isArmed: Bool) {
        commandDigitHintTask?.cancel()
        commandDigitHintTask = nil

        guard isArmed else {
            withAnimation(.easeOut(duration: 0.08)) {
                showCommandDigitHints = false
            }
            return
        }

        commandDigitHintTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    showCommandDigitHints = true
                }
                commandDigitHintTask = nil
            } catch {}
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
                case .collapsed: if !model.leaveScope() { model.hide() }
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
            Button("Settings") { onOpenSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Button("Actions") { setSurface(surface == .collapsed ? .actions : .collapsed) }
                .keyboardShortcut("k", modifiers: .command)
            if surface != .collapsed {
                Button("Aliases") { if model.selection?.bundleID != nil { setSurface(.aliases) } }
                    .keyboardShortcut("a", modifiers: .command)
            }
            Button("Reveal") { if let selection = model.selection { model.revealInFinder(selection) } }
                .keyboardShortcut("r", modifiers: .command)
            Button("Sort Processes") { model.toggleProcessSort() }
                .keyboardShortcut("s", modifiers: .command)
            Button("Open Next Event") { model.openNextEvent() }
                .keyboardShortcut("j", modifiers: .command)
            Button("Hide from Search") {
                guard let selection = model.selection else { return }
                setSurface(.collapsed)
                model.hideFromSearch(selection)
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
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

/// Installed only while an action surface is open, so ordinary typing doesn't touch the panel.
private struct SearchTextObserver: View {
    let model: LauncherModel
    let onChange: () -> Void

    var body: some View {
        Color.clear.onChange(of: model.searchText) { onChange() }
    }
}

private struct OpenSelectedButton: View {
    let model: LauncherModel

    var body: some View {
        Button { model.submitSelected() } label: {
            HStack(spacing: 6) {
                Text((model.primaryAction ?? .open).title)
                    .frame(minWidth: 34)
                KeyCap(symbol: "return")
            }
        }
        .buttonStyle(.actionBar)
        .disabled(model.primaryAction == nil)
    }
}

/// The event that is about to start, with its call or the time it takes to get there.
private struct NextEventRow: View {
    let model: LauncherModel

    var body: some View {
        if let event = model.nextEvent, model.scope == .root {
            Button { model.openNextEvent() } label: {
                HStack(spacing: PanelMetrics.padding) {
                    Image(systemName: symbol(for: event))
                        .foregroundStyle(.tint)
                        .frame(width: PanelMetrics.iconSize)
                    Text(event.title)
                        .fontWeight(.medium)
                    Text([event.countdown(at: .now), event.travelSummary(at: .now)].compactMap(\.self).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    if event.meetingURL != nil {
                        Text("Join")
                            .fontWeight(.medium)
                    }
                    KeyChord("⌘", "J")
                }
                .font(.callout)
                .lineLimit(1)
                .padding(.horizontal, PanelMetrics.padding)
                .frame(height: PanelMetrics.eventHeight - PanelMetrics.eventMargin * 2)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: PanelMetrics.highlightRadius))
                .contentShape(.rect(cornerRadius: PanelMetrics.highlightRadius))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, PanelMetrics.edge)
            .padding(.vertical, PanelMetrics.eventMargin)
        }
    }

    private func symbol(for event: CalendarEvent) -> String {
        if event.meetingURL != nil { return "video.fill" }
        return event.travel.map { $0.isWalk ? "figure.walk" : "car.fill" } ?? "calendar"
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
