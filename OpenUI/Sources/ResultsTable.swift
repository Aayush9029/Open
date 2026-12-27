import AppKit
import CoreText
import OpenKit
import SwiftUI

/// The results list in AppKit. Profiling showed SwiftUI spending most of each keystroke updating
/// and measuring lazy stack rows; here a keystroke only redraws the visible rows. The scroll view
/// observes the model itself, so typing and arrow keys skip the SwiftUI graph.
struct ResultsTable: NSViewRepresentable {
    let model: LauncherModel
    let showsShortcutHints: Bool

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scrollView }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.showsShortcutHints = showsShortcutHints
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    fileprivate struct Content {
        var apps: [AppEntry]
        var query: String
        var scope: Scope
        var isScopeLoaded: Bool
        var pendingConfirmation: AppEntry.ID?
        var aliases: [String: [String]]
        var showsShortcutHints: Bool
        var processSort: ProcessSort

        static func sameApps(_ lhs: [AppEntry], _ rhs: [AppEntry]) -> Bool {
            guard lhs.count == rhs.count else { return false }
            if lhs.isEmpty { return true }
            let sameBuf = lhs.withUnsafeBufferPointer { l in
                rhs.withUnsafeBufferPointer { r in l.baseAddress == r.baseAddress }
            }
            return sameBuf || lhs == rhs
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let scrollView = ResultsScrollView()
        private let table = ResultsTableView()
        private let model: LauncherModel
        private var content = Content(apps: [], query: "", scope: .root, isScopeLoaded: false, aliases: [:], showsShortcutHints: false, processSort: .cpu)
        private var selection: AppEntry.ID?
        private var selectionIndex: Int?
        private var emptyView: NSView?
        nonisolated(unsafe) private var closeObserver: NSObjectProtocol?
        var showsShortcutHints = false {
            didSet { if showsShortcutHints != oldValue { scrollView.needsLayout = true } }
        }

        init(model: LauncherModel) {
            self.model = model
            super.init()
            let column = NSTableColumn(identifier: .init("app"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            table.headerView = nil
            table.style = .plain
            table.backgroundColor = .clear
            table.selectionHighlightStyle = .none
            table.intercellSpacing = NSSize(width: 0, height: PanelMetrics.rowSpacing)
            table.refusesFirstResponder = true
            table.dataSource = self
            table.delegate = self
            table.target = self
            table.action = #selector(clicked)
            table.doubleAction = #selector(doubleClicked)
            table.setAccessibilityLabel("Apps")

            scrollView.sync = { [weak self] in self?.sync() }
            scrollView.documentView = table
            scrollView.drawsBackground = false
            scrollView.hasVerticalScroller = false
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: PanelMetrics.edge, right: 0)

            closeObserver = NotificationCenter.default.addObserver(
                forName: LauncherModel.panelDidCloseNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    TextCache.shared.clear()
                    self?.drainAfterClose()
                }
            }
        }

        deinit {
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        }

        private func drainAfterClose() {
            // Releasing the emoji grid's recycled views returns their subviews and layers on close.
            if content.scope.columns > 1 {
                table.reloadData()
            }
        }

        private func sync() {
            let newApps = model.filteredApps
            let newQuery = model.searchText
            let newScope = model.scope
            let newScopeLoaded = model.isScopeLoaded
            let newPending = model.pendingConfirmation
            let newAliases = model.appAliases
            let newHints = showsShortcutHints
            let newSort = model.processSort
            let newSelection = model.selection?.id

            let old = content
            let appsUnchanged = Content.sameApps(old.apps, newApps)
            let contentChanged = !appsUnchanged
                || old.query != newQuery
                || old.scope != newScope
                || old.isScopeLoaded != newScopeLoaded
                || old.pendingConfirmation != newPending
                || old.showsShortcutHints != newHints
                || old.processSort != newSort
                || old.aliases != newAliases
            let selectionChanged = selection != newSelection
            guard contentChanged || selectionChanged else { return }

            let oldSelection = selection
            let oldSelectionIndex = selectionIndex
            content = Content(
                apps: newApps, query: newQuery, scope: newScope, isScopeLoaded: newScopeLoaded,
                pendingConfirmation: newPending, aliases: newAliases, showsShortcutHints: newHints, processSort: newSort
            )
            selection = newSelection
            selectionIndex = Self.findSelectionIndex(newSelection, in: newApps, hint: appsUnchanged ? oldSelectionIndex : nil)

            // Layout can run inside SwiftUI's animation group, which would animate the table's height.
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            NSAnimationContext.current.allowsImplicitAnimation = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)

            if old.scope.columns != newScope.columns {
                table.reloadData()
                configureVisibleRows()
            } else if contentChanged {
                if old.apps.count != newApps.count {
                    table.noteNumberOfRowsChanged()
                }
                configureVisibleRows()
            } else if selectionChanged {
                configureSelectionChange(oldIndex: oldSelectionIndex, oldID: oldSelection, newIndex: selectionIndex)
            }
            if selectionChanged || old.query != newQuery { scrollToSelection() }

            CATransaction.commit()
            NSAnimationContext.endGrouping()
            if newApps.isEmpty || emptyView != nil { updateEmptyView() }
        }

        private static func findSelectionIndex(_ id: AppEntry.ID?, in apps: [AppEntry], hint: Int?) -> Int? {
            guard let id else { return nil }
            if let hint {
                for candidate in [hint, hint + 1, hint - 1] where apps.indices.contains(candidate) && apps[candidate].id == id {
                    return candidate
                }
            }
            return apps.firstIndex { $0.id == id }
        }

        private func configureSelectionChange(oldIndex: Int?, oldID: AppEntry.ID?, newIndex: Int?) {
            let columns = content.scope.columns
            if columns > 1, let header = table.view(atColumn: 0, row: 0, makeIfNecessary: false) {
                configure(header, row: 0)
            }
            let oldRow = oldIndex.map { $0 / columns + 1 }
            let newRow = newIndex.map { $0 / columns + 1 }
            if let oldRow, oldRow < table.numberOfRows,
               let view = table.view(atColumn: 0, row: oldRow, makeIfNecessary: false) {
                configure(view, row: oldRow)
            } else if oldID != nil {
                configureVisibleRows()
                return
            }
            if let newRow, newRow != oldRow, newRow < table.numberOfRows,
               let view = table.view(atColumn: 0, row: newRow, makeIfNecessary: false) {
                configure(view, row: newRow)
            }
        }

        private func updateEmptyView() {
            emptyView?.removeFromSuperview()
            emptyView = nil
            table.isHidden = content.apps.isEmpty && (content.scope == .root ? !content.query.isEmpty : content.isScopeLoaded)
            guard table.isHidden else { return }
            let view = NSHostingView(rootView: emptyMessage
                .padding(.horizontal, PanelMetrics.content)
                .padding(.top, 72)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
            view.frame = scrollView.bounds
            view.autoresizingMask = [.width, .height]
            scrollView.addSubview(view)
            emptyView = view
        }

        @ViewBuilder private var emptyMessage: some View {
            if content.query.isEmpty {
                let message = content.scope.emptyMessage
                let isOff = content.scope == .clipboard && !model.keepsClipboardHistory
                ContentUnavailableView(
                    message.title, systemImage: message.symbol,
                    description: Text(isOff ? "Turn on clipboard history in Settings." : message.detail)
                )
            } else {
                ContentUnavailableView.search(text: content.query)
            }
        }

        private func configureVisibleRows() {
            table.enumerateAvailableRowViews { rowView, row in
                self.configure(rowView.view(atColumn: 0) as? NSView, row: row)
            }
        }

        private func configure(_ view: NSView?, row: Int) {
            switch view {
            case let header as HeaderView:
                header.title = headerTitle
                header.sort = content.scope == .processes ? content.processSort : nil
            case let grid as EmojiRowView:
                let start = (row - 1) * content.scope.columns
                let end = min(start + content.scope.columns, content.apps.count)
                grid.show(start < end ? content.apps[start..<end] : [], selection: selection)
            case let view as ResultRowView:
                let index = row - 1
                guard content.apps.indices.contains(index) else { return }
                let app = content.apps[index]
                view.apply(
                    app: app,
                    chips: chips(for: app),
                    shortcutHint: content.showsShortcutHints ? Self.digitHint(for: index) : nil,
                    isSelected: app.id == selection,
                    prompt: model.confirmationPrompt(for: app)
                )
            default:
                break
            }
        }

        /// A grid has no room for names, so the header shows the selected one.
        private var headerTitle: String {
            if content.scope.columns > 1, let selected = model.selection { return selected.name }
            return content.query.isEmpty ? content.scope.title : "Results"
        }

        /// The matched alias leads so results never look arbitrary; up to three chips total.
        private func chips(for app: AppEntry) -> [String] {
            guard let bundleID = app.bundleID, let aliases = content.aliases[bundleID], !aliases.isEmpty else { return [] }
            guard let matched = model.matchedAlias(for: app, query: content.query) else {
                return aliases.count <= 3 ? aliases : Array(aliases.prefix(3))
            }
            return Array(([matched] + aliases.filter { $0 != matched }).prefix(3))
        }

        /// Rows 1–9 map to ⌘1–⌘9; the tenth row takes ⌘0, matching the digit order on the keyboard.
        private static func digitHint(for index: Int) -> String? {
            index < 10 ? "\((index + 1) % 10)" : nil
        }

        private func scrollToSelection() {
            guard let index = selectionIndex else { return }
            let clip = scrollView.contentView
            let row = table.rect(ofRow: index / content.scope.columns + 1)
            let limit = max(0, table.frame.height + scrollView.contentInsets.bottom - clip.bounds.height)
            let target = NSPoint(x: 0, y: min(max(0, row.midY - clip.bounds.height / 2), limit))
            guard target != clip.bounds.origin else { return }
            clip.setBoundsOrigin(target)
            scrollView.reflectScrolledClipView(clip)
        }

        @objc private func clicked() {
            guard content.scope.columns == 1, let app = clickedApp else { return }
            model.selection = app
        }

        @objc private func doubleClicked() {
            guard let app = clickedApp else { return }
            model.submit(app)
        }

        func open(_ app: AppEntry) { model.submit(app) }

        private var clickedApp: AppEntry? {
            let index = table.clickedRow - 1
            return content.apps.indices.contains(index) ? content.apps[index] : nil
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            let columns = content.scope.columns
            return (content.apps.count + columns - 1) / columns + 1
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            if row == 0 { return PanelMetrics.headerHeight }
            return content.scope.columns > 1 ? PanelMetrics.gridRowHeight : PanelMetrics.rowHeight
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let isGrid = content.scope.columns > 1
            let identifier = NSUserInterfaceItemIdentifier(row == 0 ? "header" : isGrid ? "grid" : "row")
            let view = tableView.makeView(withIdentifier: identifier, owner: nil) ?? {
                let view: NSView = row == 0 ? HeaderView { [model] in model.sortProcesses(by: $0) } : isGrid ? EmojiRowView(columns: content.scope.columns) : ResultRowView()
                view.identifier = identifier
                return view
            }()
            configure(view, row: row)
            return view
        }
    }
}

final class ResultsScrollView: NSScrollView {
    var sync: (() -> Void)?

    /// AppKit tracks observable reads made during layout and requests another pass when they change.
    override func layout() {
        sync?()
        super.layout()
    }

    override func invalidateIntrinsicContentSize() {}
}

private final class ResultsTableView: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

/// Widths of the number columns in the process list, shared by its rows and its header.
private enum ProcessColumns {
    static let cpuWidth: CGFloat = 68
    static let memoryWidth: CGFloat = 80
}

/// The section label. In the process list it also names the number columns, which sort the list.
private final class HeaderView: NSView {
    private static let font = NSFont.preferredFont(forTextStyle: .caption1)
    private static let labelHeight: CGFloat = 16

    private let label = NSTextField(labelWithString: "")
    private let onSort: (ProcessSort) -> Void
    private var buttons: [(sort: ProcessSort, button: NSButton)] = []

    var title = "" {
        didSet { if title != oldValue { label.stringValue = title } }
    }

    var sort: ProcessSort? {
        didSet { if sort != oldValue { updateButtons() } }
    }

    init(onSort: @escaping (ProcessSort) -> Void) {
        self.onSort = onSort
        super.init(frame: .zero)
        label.font = Self.font
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutLabels()
    }

    private func layoutLabels() {
        let edge = bounds.maxX - PanelMetrics.content
        // Slightly low, so that the label belongs to the rows below it.
        let y = (bounds.height - Self.labelHeight) / 2 - 2
        let columns = ProcessColumns.memoryWidth + ProcessColumns.cpuWidth
        label.frame = NSRect(
            x: PanelMetrics.content, y: y,
            width: max(0, edge - PanelMetrics.content - (sort == nil ? 0 : columns)), height: Self.labelHeight
        )
        for (sort, button) in buttons {
            let width = sort == .cpu ? ProcessColumns.cpuWidth : ProcessColumns.memoryWidth
            button.frame = NSRect(x: edge - (sort == .cpu ? columns : width), y: -0.5, width: width, height: bounds.height)
        }
    }

    private func updateButtons() {
        if sort != nil, buttons.isEmpty {
            buttons = [ProcessSort.cpu, .memory].map { sort in
                let button = NSButton(title: "", target: self, action: sort == .cpu ? #selector(sortByCPU) : #selector(sortByMemory))
                button.isBordered = false
                button.alignment = .right
                button.refusesFirstResponder = true
                button.toolTip = sort == .cpu ? "Sort by CPU (⌘S)" : "Sort by Memory (⌘S)"
                button.setAccessibilityLabel(sort == .cpu ? "Sort by CPU" : "Sort by Memory")
                addSubview(button)
                return (sort, button)
            }
        }
        for (column, button) in buttons {
            let isActive = column == sort
            button.isHidden = sort == nil
            button.setAccessibilitySelected(isActive)
            button.attributedTitle = NSAttributedString(string: (isActive ? "↓ " : "") + (column == .cpu ? "CPU" : "Memory"), attributes: [
                .font: Self.font, .foregroundColor: isActive ? NSColor.labelColor : .secondaryLabelColor,
                .paragraphStyle: {
                    let style = NSMutableParagraphStyle()
                    style.alignment = .right
                    return style
                }(),
            ])
        }
        layoutLabels()
    }

    @objc private func sortByCPU() { onSort(.cpu) }
    @objc private func sortByMemory() { onSort(.memory) }
}

/// One row of the emoji grid, with a tile for each emoji.
private final class EmojiRowView: NSView {
    private let cells: [EmojiCell]
    private var normalColor: CGColor?
    private var selectedColor: CGColor?

    init(columns: Int) {
        cells = (0..<columns).map { _ in EmojiCell() }
        super.init(frame: .zero)
        resolveColors()
        for cell in cells {
            cell.applyColors(normal: normalColor, selected: selectedColor)
            addSubview(cell)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ items: ArraySlice<AppEntry>, selection: AppEntry.ID?) {
        for (offset, cell) in cells.enumerated() {
            let index = items.startIndex + offset
            let item = items.indices.contains(index) ? items[index] : nil
            cell.update(item: item, isSelected: item != nil && item?.id == selection, normal: normalColor, selected: selectedColor)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveColors()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for cell in cells { cell.applyColors(normal: normalColor, selected: selectedColor) }
        CATransaction.commit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        let row = bounds.insetBy(dx: PanelMetrics.edge, dy: 0)
        let spacing = PanelMetrics.gridSpacing
        let slot = (row.width + spacing) / CGFloat(cells.count)
        let height = row.height + PanelMetrics.rowSpacing - spacing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (column, cell) in cells.enumerated() {
            cell.frame = NSRect(x: row.minX + slot * CGFloat(column), y: row.midY - height / 2, width: slot - spacing, height: height)
        }
        CATransaction.commit()
    }

    private func resolveColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            selectedColor = NSColor.controlAccentColor.cgColor
            normalColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        }
    }
}

private final class EmojiCell: NSView {
    private static let iconSize = 38
    private let icon = CALayer()
    private var item: AppEntry?
    private var isSelected = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PanelMetrics.highlightRadius
        layer?.addSublayer(icon)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(item newItem: AppEntry?, isSelected newSelected: Bool, normal: CGColor?, selected: CGColor?) {
        if item?.id != newItem?.id {
            item = newItem
            if let newItem {
                if let text = newItem.snippet?.text {
                    icon.contents = IconCache.shared.emoji(text, points: Self.iconSize)
                } else {
                    icon.contents = IconCache.shared.icon(for: newItem.iconURL, points: Self.iconSize)
                }
                if isHidden { isHidden = false }
                toolTip = newItem.name
                setAccessibilityLabel(newItem.name)
            } else {
                icon.contents = nil
                if !isHidden { isHidden = true }
                toolTip = nil
                setAccessibilityLabel(nil)
            }
        }
        if isSelected != newSelected {
            isSelected = newSelected
            layer?.backgroundColor = newSelected ? selected : normal
            setAccessibilitySelected(newSelected)
        }
    }

    func applyColors(normal: CGColor?, selected: CGColor?) {
        layer?.backgroundColor = isSelected ? selected : normal
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        let side = CGFloat(Self.iconSize)
        icon.frame = NSRect(x: (newSize.width - side) / 2, y: (newSize.height - side) / 2, width: side, height: side)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { _ = accessibilityPerformPress() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let table = enclosingScrollView?.documentView as? NSTableView,
              let coordinator = table.delegate as? ResultsTable.Coordinator, let item else { return false }
        coordinator.open(item)
        return true
    }
}

private final class ResultRowView: NSView {
    private static let chipPadding = NSSize(width: 8, height: 3)
    private static let hintPadding = NSSize(width: 9, height: 4)

    private let highlight = CALayer()
    private let icon = CALayer()
    private let nameLayer = CALayer()
    private let detailLayer = CALayer()
    private let sourceIcon = CALayer()
    private let noteLayer = CALayer()
    private let cpuLayer = CALayer()
    private let memoryLayer = CALayer()
    private var chipLayers: [CALayer] = []
    private var hintLayer: CALayer?

    private var app: AppEntry?
    private var chips: [String] = []
    private var shortcutHint: String?
    private var isSelected = false
    private var prompt: String?

    private var nameString: String?
    private var detailString: String?
    private var noteString: String?
    private var cpuString: String?
    private var memoryString: String?
    private var hasSourceIcon = false

    private var nameLine: TextLine?
    private var detailLine: TextLine?
    private var noteLine: TextLine?
    private var cpuLine: TextLine?
    private var memoryLine: TextLine?
    private var chipLines: [TextLine] = []
    private var hintLine: TextLine?
    private var currentScale: CGFloat = 2
    private var palette: RowPalette?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        highlight.cornerRadius = PanelMetrics.highlightRadius
        highlight.isHidden = true
        for sub in [detailLayer, sourceIcon, noteLayer, cpuLayer, memoryLayer] { sub.isHidden = true }
        [highlight, icon, nameLayer, detailLayer, sourceIcon, noteLayer, cpuLayer, memoryLayer].forEach { layer?.addSublayer($0) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        withoutActions {
            layoutLayers()
            renderTexts()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        guard scale != currentScale else { return }
        currentScale = scale
        withoutActions { renderTexts() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        palette = nil
        withoutActions {
            applyHighlightAndBadgeColors()
            renderTexts()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let table = enclosingScrollView?.documentView as? NSTableView,
              let coordinator = table.delegate as? ResultsTable.Coordinator,
              let app else { return false }
        coordinator.open(app)
        return true
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    func apply(app newApp: AppEntry, chips newChips: [String], shortcutHint newHint: String?, isSelected newSelected: Bool, prompt newPrompt: String?) {
        let sameApp = if let oldApp = app {
            oldApp.id == newApp.id
                && (oldApp.item == nil && newApp.item == nil || oldApp.item == newApp.item)
                && (oldApp.snippet == nil && newApp.snippet == nil || oldApp.snippet == newApp.snippet)
                && oldApp.name == newApp.name
        } else {
            false
        }
        let selectionChanged = isSelected != newSelected
        let promptChanged = prompt != newPrompt
        let chipsChanged = chips != newChips
        let hintChanged = shortcutHint != newHint
        guard !sameApp || selectionChanged || promptChanged || chipsChanged || hintChanged else { return }

        app = newApp
        prompt = newPrompt

        if selectionChanged {
            isSelected = newSelected
            highlight.isHidden = !newSelected
            setAccessibilitySelected(newSelected)
        }

        var needsLayout = false
        var needsRender = selectionChanged

        if !sameApp {
            icon.contents = IconCache.shared.icon(for: newApp.iconURL, points: Int(PanelMetrics.iconSize))
        }

        if !sameApp || promptChanged {
            let cache = TextCache.shared
            nameString = newApp.name
            nameLine = cache.line(newApp.name, style: .name)

            let sub = newPrompt ?? newApp.subtitle
            detailString = sub
            detailLine = sub.map { cache.line($0, style: .detail) }

            let process = newApp.item?.process
            cpuString = process?.cpuText
            cpuLine = cpuString.map { cache.line($0, style: .note) }
            memoryString = process?.memoryText
            memoryLine = memoryString.map { cache.line($0, style: .note) }

            let n = newApp.snippet?.note
            noteString = n
            noteLine = n.map { cache.line($0, style: .note) }

            if let source = newApp.source {
                sourceIcon.contents = IconCache.shared.icon(for: source.iconURL, points: 16)
                hasSourceIcon = true
            } else if hasSourceIcon {
                sourceIcon.contents = nil
                hasSourceIcon = false
            }

            setAccessibilityLabel([
                newApp.name, sub, cpuString.map { "CPU \($0)" },
                memoryString.map { "Memory \($0)" }, n, newApp.source?.name,
            ].compactMap(\.self).joined(separator: ", "))

            needsLayout = true
            needsRender = true
        }

        if chipsChanged {
            chips = newChips
            let cache = TextCache.shared
            chipLines = newChips.map { cache.line($0, style: .chip) }
            while chipLayers.count < newChips.count {
                let chip = CALayer()
                layer?.addSublayer(chip)
                chipLayers.append(chip)
            }
            for i in 0..<chipLayers.count {
                let hidden = i >= newChips.count
                if chipLayers[i].isHidden != hidden { chipLayers[i].isHidden = hidden }
                if !hidden {
                    chipLayers[i].cornerRadius = chipLines[i].fittingSize(padding: Self.chipPadding).height / 2
                }
            }
            needsLayout = true
            needsRender = true
        }

        if hintChanged {
            shortcutHint = newHint
            if let newHint {
                let text = "⌘ \(newHint)"
                hintLine = TextCache.shared.line(text, style: .hint)
                if hintLayer == nil {
                    let h = CALayer()
                    h.cornerRadius = 6
                    layer?.addSublayer(h)
                    hintLayer = h
                }
                hintLayer?.isHidden = false
            } else {
                hintLine = nil
                hintLayer?.isHidden = true
            }
            needsLayout = true
            needsRender = true
        }

        if needsLayout { layoutLayers() }
        if needsRender {
            applyHighlightAndBadgeColors()
            renderTexts()
        }
    }

    private func resolvedPalette() -> RowPalette {
        if let palette, palette.generation == TextCache.shared.colorGeneration { return palette }
        let p = TextCache.shared.palette(for: effectiveAppearance)
        palette = p
        return p
    }

    private func applyHighlightAndBadgeColors() {
        let p = resolvedPalette()
        highlight.backgroundColor = p.highlight
        let chipBg = isSelected ? p.chipBgSelected : p.chipBgNormal
        for i in 0..<chips.count {
            chipLayers[i].backgroundColor = chipBg
        }
        if let hintLayer, !hintLayer.isHidden {
            hintLayer.backgroundColor = isSelected ? p.hintBgSelected : p.hintBgNormal
        }
    }

    private func layoutLayers() {
        let row = bounds.insetBy(dx: PanelMetrics.edge, dy: 0)
        highlight.frame = row
        let iconSize = PanelMetrics.iconSize
        icon.frame = NSRect(x: PanelMetrics.content, y: row.midY - iconSize / 2, width: iconSize, height: iconSize)

        let edge = bounds.maxX - PanelMetrics.content
        var trailing = edge
        let hasHint = hintLine != nil

        if hasHint, let hintLayer, let hintLine {
            let size = hintLine.fittingSize(padding: Self.hintPadding)
            hintLayer.frame = NSRect(x: edge - size.width, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
            trailing = hintLayer.frame.minX - 8
            if !sourceIcon.isHidden { sourceIcon.isHidden = true }
            if !noteLayer.isHidden { noteLayer.isHidden = true }
            if !cpuLayer.isHidden { cpuLayer.isHidden = true }
            if !memoryLayer.isHidden { memoryLayer.isHidden = true }
        } else {
            if let memoryLine, let cpuLine {
                let memSize = memoryLine.fittingSize(padding: .zero)
                memoryLayer.frame = NSRect(x: edge - memSize.width, y: bounds.midY - memSize.height / 2, width: memSize.width, height: memSize.height)
                let cpuSize = cpuLine.fittingSize(padding: .zero)
                cpuLayer.frame = NSRect(x: edge - ProcessColumns.memoryWidth - cpuSize.width, y: bounds.midY - cpuSize.height / 2, width: cpuSize.width, height: cpuSize.height)
                if memoryLayer.isHidden { memoryLayer.isHidden = false }
                if cpuLayer.isHidden { cpuLayer.isHidden = false }
                trailing = edge - ProcessColumns.memoryWidth - ProcessColumns.cpuWidth
            } else {
                if !memoryLayer.isHidden { memoryLayer.isHidden = true }
                if !cpuLayer.isHidden { cpuLayer.isHidden = true }
            }

            if hasSourceIcon {
                sourceIcon.frame = NSRect(x: trailing - 16, y: row.midY - 8, width: 16, height: 16)
                if sourceIcon.isHidden { sourceIcon.isHidden = false }
                trailing -= 24
            } else if !sourceIcon.isHidden {
                sourceIcon.isHidden = true
            }

            if let noteLine {
                let nSize = noteLine.fittingSize(padding: .zero)
                noteLayer.frame = NSRect(x: trailing - nSize.width, y: bounds.midY - nSize.height / 2, width: nSize.width, height: nSize.height)
                if noteLayer.isHidden { noteLayer.isHidden = false }
                trailing = noteLayer.frame.minX - 8
            } else if !noteLayer.isHidden {
                noteLayer.isHidden = true
            }
        }

        for i in stride(from: chips.count - 1, through: 0, by: -1) {
            let size = chipLines[i].fittingSize(padding: Self.chipPadding)
            chipLayers[i].frame = NSRect(x: trailing - size.width, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
            trailing = chipLayers[i].frame.minX - 4
        }

        let x = PanelMetrics.text
        if let nameLine {
            let size = nameLine.fittingSize(padding: .zero)
            nameLayer.frame = NSRect(x: x, y: row.midY - size.height / 2, width: min(size.width, max(0, trailing - 8 - x)), height: size.height)
            if nameLayer.isHidden { nameLayer.isHidden = false }
        } else if !nameLayer.isHidden {
            nameLayer.isHidden = true
        }

        if let detailLine {
            let detailSize = detailLine.fittingSize(padding: .zero)
            let detailX = nameLayer.frame.maxX + 8
            let avail = max(0, trailing - 8 - detailX)
            detailLayer.frame = NSRect(x: detailX, y: row.midY - detailSize.height / 2, width: min(detailSize.width, avail), height: detailSize.height)
            let hide = avail <= 0
            if detailLayer.isHidden != hide { detailLayer.isHidden = hide }
        } else if !detailLayer.isHidden {
            detailLayer.isHidden = true
        }
    }

    private func renderTexts() {
        let p = resolvedPalette()
        let scale = window?.backingScaleFactor ?? currentScale
        currentScale = scale
        let cache = TextCache.shared

        let primary = isSelected ? p.primarySelected : p.primaryNormal
        let secondary = isSelected ? p.secondarySelected : p.secondaryNormal

        if let nameString, let nameLine, !nameLayer.isHidden {
            nameLayer.contentsScale = scale
            nameLayer.contents = cache.image(
                text: nameString, line: nameLine, style: .name, color: primary,
                width: nameLayer.bounds.width, padding: .zero, scale: scale
            )
        }
        if let detailString, let detailLine, !detailLayer.isHidden {
            detailLayer.contentsScale = scale
            detailLayer.contents = cache.image(
                text: detailString, line: detailLine, style: .detail, color: secondary,
                width: detailLayer.bounds.width, padding: .zero, scale: scale
            )
        }
        if let noteString, let noteLine, !noteLayer.isHidden {
            noteLayer.contentsScale = scale
            noteLayer.contents = cache.image(
                text: noteString, line: noteLine, style: .note, color: secondary,
                width: noteLayer.bounds.width, padding: .zero, scale: scale
            )
        }
        if let cpuString, let cpuLine, !cpuLayer.isHidden {
            cpuLayer.contentsScale = scale
            cpuLayer.contents = cache.image(
                text: cpuString, line: cpuLine, style: .note, color: secondary,
                width: cpuLayer.bounds.width, padding: .zero, scale: scale
            )
        }
        if let memoryString, let memoryLine, !memoryLayer.isHidden {
            memoryLayer.contentsScale = scale
            memoryLayer.contents = cache.image(
                text: memoryString, line: memoryLine, style: .note, color: secondary,
                width: memoryLayer.bounds.width, padding: .zero, scale: scale
            )
        }
        for i in 0..<chips.count {
            let layer = chipLayers[i]
            layer.contentsScale = scale
            layer.contents = cache.image(
                text: chips[i], line: chipLines[i], style: .chip, color: secondary,
                width: layer.bounds.width, padding: Self.chipPadding, scale: scale
            )
        }
        if let shortcutHint, let hintLine, let hintLayer, !hintLayer.isHidden {
            hintLayer.contentsScale = scale
            hintLayer.contents = cache.image(
                text: "⌘ \(shortcutHint)", line: hintLine, style: .hint, color: primary,
                width: hintLayer.bounds.width, padding: Self.hintPadding, scale: scale
            )
        }
    }
}

@MainActor
private enum TextStyle: UInt8, Hashable {
    case name, detail, note, chip, hint

    var font: NSFont {
        switch self {
        case .name: Self.nameFont
        case .detail: Self.detailFont
        case .note: Self.noteFont
        case .chip: Self.chipFont
        case .hint: Self.hintFont
        }
    }

    var attributes: [NSAttributedString.Key: Any] {
        switch self {
        case .name: Self.nameAttrs
        case .detail: Self.detailAttrs
        case .note: Self.noteAttrs
        case .chip: Self.chipAttrs
        case .hint: Self.hintAttrs
        }
    }

    private static let nameFont = NSFont.systemFont(ofSize: 15)
    private static let detailFont = NSFont.systemFont(ofSize: 13)
    private static let noteFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private static let chipFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let hintFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    private static let colorKey = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)
    private static let nameAttrs: [NSAttributedString.Key: Any] = [.font: nameFont, colorKey: true]
    private static let detailAttrs: [NSAttributedString.Key: Any] = [.font: detailFont, colorKey: true]
    private static let noteAttrs: [NSAttributedString.Key: Any] = [.font: noteFont, colorKey: true]
    private static let chipAttrs: [NSAttributedString.Key: Any] = [.font: chipFont, colorKey: true]
    private static let hintAttrs: [NSAttributedString.Key: Any] = [.font: hintFont, colorKey: true]
}

private struct ResolvedColor {
    let cgColor: CGColor
    let key: UInt32
}

private struct RowPalette {
    let generation: Int
    let highlight: CGColor
    let primarySelected: ResolvedColor
    let primaryNormal: ResolvedColor
    let secondarySelected: ResolvedColor
    let secondaryNormal: ResolvedColor
    let chipBgSelected: CGColor
    let chipBgNormal: CGColor
    let hintBgSelected: CGColor
    let hintBgNormal: CGColor
}

/// Caches typeset lines and pre-rendered text bitmaps so keystrokes and arrow keys reuse pixels
/// instead of running CoreText and CoreAnimation display passes on every row.
@MainActor
private final class TextCache {
    static let shared = TextCache()

    private struct LineKey: Hashable {
        let text: String
        let style: TextStyle
    }

    private struct BitmapKey: Hashable {
        let text: String
        let style: TextStyle
        let colorKey: UInt32
        let truncatedWidth: Int
        let scale: Int
    }

    private static let colorSpace = CGColorSpaceCreateDeviceRGB()
    private static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    private static let ellipsis: CTLine = CTLineCreateWithAttributedString(
        NSAttributedString(string: "…", attributes: TextStyle.name.attributes)
    )

    private var lines: [LineKey: TextLine] = [:]
    private var bitmaps: [BitmapKey: (image: CGImage, bytes: Int)] = [:]
    private var previousBitmaps: [BitmapKey: (image: CGImage, bytes: Int)] = [:]
    private var bitmapBytes = 0
    private var palettes: [NSAppearance.Name: RowPalette] = [:]
    private(set) var colorGeneration = 0

    /// Two-generation cache keeps hot bitmaps across typing rounds while bounding scroll footprint.
    private static let generationByteLimit = 2_000_000

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.palettes.removeAll()
                self?.bitmaps.removeAll()
                self?.previousBitmaps.removeAll()
                self?.bitmapBytes = 0
                self?.colorGeneration &+= 1
            }
        }
    }

    func clear() {
        lines.removeAll()
        bitmaps.removeAll()
        previousBitmaps.removeAll()
        bitmapBytes = 0
    }

    func palette(for appearance: NSAppearance) -> RowPalette {
        if let cached = palettes[appearance.name] { return cached }
        var resolved: RowPalette!
        appearance.performAsCurrentDrawingAppearance {
            let selectedPrimary = NSColor.alternateSelectedControlTextColor
            let normalPrimary = NSColor.labelColor
            let normalSecondary = NSColor.labelColor.withAlphaComponent(0.65)
            resolved = RowPalette(
                generation: colorGeneration,
                highlight: NSColor.controlAccentColor.cgColor,
                primarySelected: Self.resolve(selectedPrimary),
                primaryNormal: Self.resolve(normalPrimary),
                secondarySelected: Self.resolve(selectedPrimary),
                secondaryNormal: Self.resolve(normalSecondary),
                chipBgSelected: selectedPrimary.withAlphaComponent(0.1).cgColor,
                chipBgNormal: normalPrimary.withAlphaComponent(0.1).cgColor,
                hintBgSelected: selectedPrimary.withAlphaComponent(0.16).cgColor,
                hintBgNormal: normalPrimary.withAlphaComponent(0.16).cgColor
            )
        }
        palettes[appearance.name] = resolved
        return resolved
    }

    func line(_ text: String, style: TextStyle) -> TextLine {
        let key = LineKey(text: text, style: style)
        if let cached = lines[key] { return cached }
        if lines.count >= 600 { lines.removeAll(keepingCapacity: true) }
        let built = TextLine(text, style: style)
        lines[key] = built
        return built
    }

    func image(
        text: String,
        line: TextLine,
        style: TextStyle,
        color: ResolvedColor,
        width: CGFloat,
        padding: NSSize,
        scale: CGFloat
    ) -> CGImage? {
        let contentMax = width - padding.width * 2
        guard width > 0, contentMax > 0 else { return nil }
        let isTruncated = line.width > contentMax
        let key = BitmapKey(
            text: text,
            style: style,
            colorKey: color.key,
            truncatedWidth: isTruncated ? Int(floor(contentMax)) : 0,
            scale: Int(scale)
        )
        if let cached = bitmaps[key] { return cached.image }
        if let prev = previousBitmaps.removeValue(forKey: key) {
            storeBitmap(prev.image, bytes: prev.bytes, for: key)
            return prev.image
        }

        let size = line.fittingSize(padding: padding)
        let drawWidth = min(size.width, width)
        let pxW = max(1, Int(ceil(drawWidth * scale)))
        let pxH = max(1, Int(ceil(size.height * scale)))
        let bytes = pxW * pxH * 4
        guard let context = CGContext(
            data: nil, width: pxW, height: pxH, bitsPerComponent: 8,
            bytesPerRow: pxW * 4, space: Self.colorSpace, bitmapInfo: Self.bitmapInfo
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(color.cgColor)
        context.textPosition = CGPoint(x: padding.width, y: padding.height + ceil(line.descent))
        if isTruncated {
            if let truncated = CTLineCreateTruncatedLine(line.line, Double(contentMax), .end, Self.ellipsis) {
                CTLineDraw(truncated, context)
            }
        } else {
            CTLineDraw(line.line, context)
        }
        guard let image = context.makeImage() else { return nil }
        storeBitmap(image, bytes: bytes, for: key)
        return image
    }

    private func storeBitmap(_ image: CGImage, bytes: Int, for key: BitmapKey) {
        if bitmapBytes + bytes > Self.generationByteLimit {
            previousBitmaps = bitmaps
            bitmaps.removeAll(keepingCapacity: true)
            bitmapBytes = 0
        }
        bitmaps[key] = (image, bytes)
        bitmapBytes += bytes
    }

    private static func resolve(_ color: NSColor) -> ResolvedColor {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let r = UInt32(max(0, min(255, Int(round(srgb.redComponent * 255)))))
        let g = UInt32(max(0, min(255, Int(round(srgb.greenComponent * 255)))))
        let b = UInt32(max(0, min(255, Int(round(srgb.blueComponent * 255)))))
        let a = UInt32(max(0, min(255, Int(round(srgb.alphaComponent * 255)))))
        return ResolvedColor(cgColor: color.cgColor, key: (r << 24) | (g << 16) | (b << 8) | a)
    }
}

/// A typeset line kept between draws.
@MainActor
private struct TextLine {
    let line: CTLine
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    init(_ text: String, style: TextStyle) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style.attributes))
        width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        self.ascent = ascent
        self.descent = descent
    }

    func fittingSize(padding: NSSize) -> NSSize {
        NSSize(
            width: ceil(width) + padding.width * 2,
            height: ceil(ascent + descent) + padding.height * 2
        )
    }
}

#if DEBUG
#Preview("Results") {
    ResultsTable(model: .preview(), showsShortcutHints: true)
        .frame(width: 760, height: 400)
        .background(.black)
}

#Preview("Results — empty search") {
    ResultsTable(model: .preview(searchText: "xyz"), showsShortcutHints: false)
        .frame(width: 760, height: 400)
        .background(.black)
}
#endif
