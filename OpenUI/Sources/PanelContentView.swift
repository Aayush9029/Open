import AppKit
import Observation
import OpenKit
import SwiftUI

/// Keep the field editor and scrolling list outside the SwiftUI layout pass on each key press.
@MainActor
public final class LauncherPanelView: NSView {
    private let model: LauncherModel
    private let onOpenSettings: () -> Void
    private let barState = ActionBarState()
    private let results: ResultsTable.Coordinator
    private let topDivider = CALayer()
    private let bottomDivider = CALayer()
    private var headerView: SearchHeaderView!
    private var actionBarHost: NSHostingView<ActionBarOverlayView>!
    private var nextEventHost: NSHostingView<NextEventRow>?

    private var modelObserverID: Int?
    private var lastObservedSearchText: String
    private var showingNextEvent = false
    private var commandDigitHintTask: Task<Void, Never>?
    private var collapseShrinkTask: Task<Void, Never>?
    private var commandHeld = false
    nonisolated(unsafe) private var flagsMonitor: Any?
    nonisolated(unsafe) private var keyObserver: NSObjectProtocol?
    nonisolated(unsafe) private var resignObserver: NSObjectProtocol?

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {}

    public init(model: LauncherModel, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
        self.results = ResultsTable.Coordinator(model: model)
        self.lastObservedSearchText = model.searchText
        super.init(frame: NSRect(origin: .zero, size: PanelMetrics.size))

        wantsLayer = true
        topDivider.opacity = 0.5
        bottomDivider.opacity = 0.5
        layer?.addSublayer(topDivider)
        layer?.addSublayer(bottomDivider)

        headerView = SearchHeaderView(
            model: model,
            onSubmit: { [weak self] in self?.model.submitSelected() },
            onMove: { [weak self] dir in self?.handleArrow(dir) ?? false },
            onDelete: { [weak self] in self?.handleAliasDelete() ?? false },
            onEscape: { [weak self] in self?.handleEscape() ?? false }
        )
        addSubview(headerView)
        addSubview(results.scrollView)

        let overlay = ActionBarOverlayView(
            model: model,
            state: barState,
            onSetSurface: { [weak self] in self?.setSurface($0) }
        )
        actionBarHost = NSHostingView(rootView: overlay)
        actionBarHost.sizingOptions = []
        addSubview(actionBarHost)

        updateDividerColors()
        syncFromModel()
        trackNextEvent()
        layoutPanel()

        modelObserverID = model.addObserver { [weak self] in self?.syncFromModel() }
    }

    isolated deinit {
        commandDigitHintTask?.cancel()
        collapseShrinkTask?.cancel()
        if let modelObserverID { model.removeObserver(modelObserverID) }
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutPanel()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDividerColors()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyObserver {
            NotificationCenter.default.removeObserver(keyObserver)
            self.keyObserver = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        guard let window else { return }
        if barState.surface == .collapsed {
            window.makeFirstResponder(headerView.searchField)
        }
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.barState.surface == .collapsed else { return }
                if self.window?.firstResponder !== self.headerView.searchField.currentEditor() {
                    self.window?.makeFirstResponder(self.headerView.searchField)
                }
            }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.commandHeld = false
                self.setCommandDigitHintsArmed(false)
                self.collapseShrinkTask?.cancel()
                self.collapseShrinkTask = nil
                if self.barState.surface != .collapsed {
                    self.barState.aliasFieldFocused = false
                    self.barState.surface = .collapsed
                    self.barState.selectedAliasIndex = nil
                }
                self.updateActionBarFrame()
            }
        }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleFlagsChanged(event)
            }
            return event
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if (window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return super.performKeyEquivalent(with: event) }
        if event.keyCode == 53, flags.isEmpty {
            return handleEscape()
        }

        guard flags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }

        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch chars {
            case ",":
                onOpenSettings()
                return true
            case "k":
                setSurface(barState.surface == .collapsed ? .actions : .collapsed)
                return true
            case "a" where barState.surface == .actions:
                if model.selection?.bundleID != nil { setSurface(.aliases) }
                return true
            case "r":
                if let selection = model.selection { model.revealInFinder(selection) }
                return true
            case "s":
                model.toggleProcessSort()
                return true
            case "j":
                model.openNextEvent()
                return true
            case "q":
                NSApp.terminate(nil)
                return true
            case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9":
                if let digit = Int(chars) {
                    launchDigit(digit)
                    return true
                }
            default:
                break
            }
        } else if flags == [.command, .shift], chars == "h" {
            if let selection = model.selection {
                setSurface(.collapsed)
                model.hideFromSearch(selection)
            }
            return true
        }

        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 126:
            if handleArrow(-1) { return }
        case 125:
            if handleArrow(1) { return }
        case 51, 117:
            if handleAliasDelete() { return }
        case 53:
            if handleEscape() { return }
        default:
            break
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        _ = handleEscape()
    }

    // MARK: Layout & sync

    private func updateDividerColors() {
        var cgColor = NSColor.separatorColor.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cgColor = NSColor.separatorColor.cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topDivider.backgroundColor = cgColor
        bottomDivider.backgroundColor = cgColor
        CATransaction.commit()
    }

    private func layoutPanel() {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        let headerH = PanelMetrics.searchHeaderHeight
        let headerFrame = NSRect(x: 0, y: 0, width: w, height: headerH)
        if headerView.frame != headerFrame { headerView.frame = headerFrame }

        let bottomDividerY = h - PanelMetrics.footerHeight - 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let topDivFrame = NSRect(x: 0, y: headerH, width: w, height: 1)
        if topDivider.frame != topDivFrame { topDivider.frame = topDivFrame }
        let botDivFrame = NSRect(x: 0, y: bottomDividerY, width: w, height: 1)
        if bottomDivider.frame != botDivFrame { bottomDivider.frame = botDivFrame }
        CATransaction.commit()

        var resultsTop = headerH + 1
        if showingNextEvent, let nextEventHost {
            let eventFrame = NSRect(x: 0, y: resultsTop, width: w, height: PanelMetrics.eventHeight)
            if nextEventHost.frame != eventFrame { nextEventHost.frame = eventFrame }
            resultsTop += PanelMetrics.eventHeight
        }

        let resultsFrame = NSRect(x: 0, y: resultsTop, width: w, height: max(0, bottomDividerY - resultsTop))
        if results.scrollView.frame != resultsFrame { results.scrollView.frame = resultsFrame }

        updateActionBarFrame()
    }

    private func updateActionBarFrame(expanding: Bool = false) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }
        let expanded = expanding || barState.surface != .collapsed || collapseShrinkTask != nil
        let barW = expanded ? w : PanelMetrics.actionBarWidth
        let barH = expanded ? h : PanelMetrics.footerHeight
        let frame = NSRect(x: w - barW, y: h - barH, width: barW, height: barH)
        if actionBarHost.frame != frame { actionBarHost.frame = frame }
    }

    private func syncFromModel() {
        let inScope = model.scope != .root
        headerView.updateScope(isInScope: inScope)

        let text = model.searchText
        if text != lastObservedSearchText {
            lastObservedSearchText = text
            if barState.surface != .collapsed {
                setSurface(.collapsed)
            }
        }

        updateNextEventVisibility()
    }

    private func trackNextEvent() {
        withObservationTracking {
            _ = model.nextEvent
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateNextEventVisibility()
                self.trackNextEvent()
            }
        }
    }

    private func updateNextEventVisibility() {
        let shouldShow = model.nextEvent != nil && model.scope == .root
        guard shouldShow != showingNextEvent else { return }
        showingNextEvent = shouldShow
        if shouldShow {
            if nextEventHost == nil {
                let host = NSHostingView(rootView: NextEventRow(model: model))
                addSubview(host, positioned: .below, relativeTo: actionBarHost)
                nextEventHost = host
            }
            nextEventHost?.isHidden = false
        } else {
            nextEventHost?.isHidden = true
        }
        layoutPanel()
    }

    // MARK: Actions & keyboard handling

    private func handleEscape() -> Bool {
        switch barState.surface {
        case .aliases:
            setSurface(.actions)
        case .actions:
            setSurface(.collapsed)
        case .collapsed:
            if !model.leaveScope() { model.hide() }
        }
        return true
    }

    private func handleArrow(_ direction: Int) -> Bool {
        switch barState.surface {
        case .collapsed:
            model.moveSelection(rows: direction)
            return true
        case .aliases:
            moveAliasSelection(direction)
            return true
        case .actions:
            return false
        }
    }

    private func handleAliasDelete() -> Bool {
        if barState.surface == .collapsed, model.searchText.isEmpty, model.leaveScope() { return true }
        guard barState.surface == .aliases, let idx = barState.selectedAliasIndex, let app = model.selection else { return false }
        let before = model.aliases(for: app)
        guard before.indices.contains(idx) else { return false }
        model.removeAlias(before[idx], from: app)
        let after = model.aliases(for: app)
        if after.isEmpty {
            barState.selectedAliasIndex = nil
            barState.aliasFieldFocused = true
        } else {
            barState.selectedAliasIndex = min(idx, after.count - 1)
        }
        return true
    }

    private func moveAliasSelection(_ direction: Int) {
        guard let app = model.selection else { return }
        let aliases = model.aliases(for: app)
        guard !aliases.isEmpty else { return }
        if direction < 0 {
            if barState.aliasFieldFocused {
                barState.aliasFieldFocused = false
                barState.selectedAliasIndex = aliases.count - 1
            } else if let idx = barState.selectedAliasIndex, idx > 0 {
                barState.selectedAliasIndex = idx - 1
            }
        } else if let idx = barState.selectedAliasIndex {
            if idx + 1 < aliases.count {
                barState.selectedAliasIndex = idx + 1
            } else {
                barState.selectedAliasIndex = nil
                barState.aliasFieldFocused = true
            }
        }
    }

    private func setSurface(_ new: ActionSurface) {
        guard barState.surface != new else { return }
        collapseShrinkTask?.cancel()
        collapseShrinkTask = nil

        barState.selectedAliasIndex = nil
        barState.aliasFieldFocused = false
        if new != .collapsed {
            updateActionBarFrame(expanding: true)
            withAnimation(.bouncy(duration: 0.35)) { barState.surface = new }
            if new == .aliases {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(200))
                    guard let self, self.barState.surface == .aliases else { return }
                    self.barState.aliasFieldFocused = true
                }
            }
        } else {
            withAnimation(.bouncy(duration: 0.35)) { barState.surface = .collapsed }
            window?.makeFirstResponder(headerView.searchField)
            collapseShrinkTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled, self.barState.surface == .collapsed else { return }
                self.collapseShrinkTask = nil
                self.updateActionBarFrame()
            }
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard window?.isKeyWindow == true else { return }
        let isCommand = event.modifierFlags.contains(.command)
        guard isCommand != commandHeld else { return }
        commandHeld = isCommand
        setCommandDigitHintsArmed(isCommand)
    }

    private func setCommandDigitHintsArmed(_ isArmed: Bool) {
        commandDigitHintTask?.cancel()
        commandDigitHintTask = nil
        guard isArmed else {
            results.showsShortcutHints = false
            return
        }
        commandDigitHintTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self else { return }
                self.results.showsShortcutHints = true
                self.commandDigitHintTask = nil
            } catch {}
        }
    }

    private func launchDigit(_ digit: Int) {
        let apps = model.filteredApps
        let index = digit == 0 ? 9 : digit - 1
        guard apps.indices.contains(index) else { return }
        model.submit(apps[index])
    }
}

@MainActor
@Observable
private final class ActionBarState {
    var surface: ActionSurface = .collapsed
    var selectedAliasIndex: Int?
    var aliasFieldFocused = false
}

private struct ActionBarOverlayView: View {
    let model: LauncherModel
    let state: ActionBarState
    let onSetSurface: (ActionSurface) -> Void

    @State private var newAlias = ""
    @FocusState private var aliasFocused: Bool

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(alignment: .bottom, spacing: PanelMetrics.edge) {
                Button { model.submitSelected() } label: {
                    HStack(spacing: 6) {
                        Text((model.primaryAction ?? .open).title)
                            .frame(minWidth: 34)
                        KeyCap(symbol: "return")
                    }
                }
                .buttonStyle(.actionBar)
                .disabled(model.primaryAction == nil)

                actionsGlass
            }
            .font(.callout)
        }
        .padding(PanelMetrics.edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .onChange(of: state.aliasFieldFocused) { _, new in aliasFocused = new }
        .onChange(of: aliasFocused) { _, new in state.aliasFieldFocused = new }
    }

    private var actionsGlass: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state.surface {
            case .collapsed:
                Button { onSetSurface(.actions) } label: {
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
                    onSetSurface(.collapsed)
                    model.submit(app)
                }) {
                    KeyCap(symbol: "return")
                }
                if model.scope == .processes {
                    ActionRow(model.processSort == .cpu ? "Sort by Memory" : "Sort by CPU", systemImage: "arrow.up.arrow.down", action: {
                        onSetSurface(.collapsed)
                        model.toggleProcessSort()
                    }) {
                        KeyChord("⌘", "S")
                    }
                }
                if app.isApp {
                    ActionRow("Reveal in Finder", systemImage: "folder", action: {
                        onSetSurface(.collapsed)
                        model.revealInFinder(app)
                    }) {
                        KeyChord("⌘", "R")
                    }
                }
                if app.bundleID != nil {
                    ActionRow("Aliases", systemImage: "character.cursor.ibeam", action: {
                        onSetSurface(.aliases)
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
                        onSetSurface(.collapsed)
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
                    Button { onSetSurface(.actions) } label: {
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
                                state.selectedAliasIndex == index ? Color.white.opacity(0.12) : .clear,
                                in: .rect(cornerRadius: 8)
                            )
                            .contentShape(.rect(cornerRadius: 8))
                            .onTapGesture {
                                aliasFocused = false
                                state.selectedAliasIndex = index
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
                            .onTapGesture { state.selectedAliasIndex = nil }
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
        guard let removedIndex = aliases.firstIndex(of: alias), state.selectedAliasIndex == removedIndex else { return }
        state.selectedAliasIndex = remaining.isEmpty ? nil : min(removedIndex, remaining.count - 1)
        if state.selectedAliasIndex == nil { aliasFocused = true }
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
    LauncherPanelView(model: .preview(), onOpenSettings: {})
}

#Preview("Panel — searching") {
    LauncherPanelView(model: .preview(searchText: "saf"), onOpenSettings: {})
}
#endif
