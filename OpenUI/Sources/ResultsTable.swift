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
        var aliasesVersion: Int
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
    final class Coordinator: NSObject {
        let scrollView = ResultsScrollView()
        private let document = ResultsDocumentView()
        private let header: HeaderView
        private let model: LauncherModel
        private var content = Content(apps: [], query: "", scope: .root, isScopeLoaded: false, aliasesVersion: -1, aliases: [:], showsShortcutHints: false, processSort: .cpu)
        private var selection: AppEntry.ID?
        private var selectionIndex: Int?
        private var visibleRows: [Int: ResultRowView] = [:]
        private var spareRows: [ResultRowView] = []
        private var visibleEmojiRows: [Int: EmojiRowView] = [:]
        private var spareEmojiRows: [EmojiRowView] = []
        private var offscreenKeys: [Int] = []
        private var contentHeight: CGFloat = 0
        private var isSyncing = false
        private var emptyView: NSView?
        nonisolated(unsafe) private var closeObserver: NSObjectProtocol?
        nonisolated(unsafe) private var boundsObserver: NSObjectProtocol?
        private var modelObserverID: Int?
        var showsShortcutHints = false {
            didSet { if showsShortcutHints != oldValue { sync() } }
        }

        private static let headerSlot = PanelMetrics.headerHeight + PanelMetrics.rowSpacing

        init(model: LauncherModel) {
            self.model = model
            self.header = HeaderView { [model] in model.sortProcesses(by: $0) }
            super.init()

            document.wantsLayer = true
            document.setAccessibilityRole(.list)
            document.setAccessibilityLabel("Apps")
            document.addSubview(header)
            document.onClick = { [weak self] point, clicks in self?.handleClick(at: point, clicks: clicks) }

            scrollView.onResize = { [weak self] in self?.sync() }
            scrollView.documentView = document
            scrollView.drawsBackground = false
            scrollView.hasVerticalScroller = false
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: PanelMetrics.edge, right: 0)
            scrollView.contentView.postsBoundsChangedNotifications = true

            modelObserverID = model.addObserver { [weak self] in self?.sync() }

            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScroll()
                }
            }

            closeObserver = NotificationCenter.default.addObserver(
                forName: LauncherModel.panelDidCloseNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    TextCache.shared.clear()
                    self?.drainAfterClose()
                }
            }
        }

        isolated deinit {
            if let modelObserverID { model.removeObserver(modelObserverID) }
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        }

        private func drainAfterClose() {
            for row in visibleEmojiRows.values { row.removeFromSuperview() }
            for row in spareEmojiRows { row.removeFromSuperview() }
            visibleEmojiRows.removeAll()
            spareEmojiRows.removeAll()
            for row in spareRows { row.removeFromSuperview() }
            spareRows.removeAll()
            header.releaseTransientButtons()
        }

        private var rowHeight: CGFloat {
            content.scope.columns > 1 ? PanelMetrics.gridRowHeight : PanelMetrics.rowHeight
        }

        private var rowStep: CGFloat {
            rowHeight + PanelMetrics.rowSpacing
        }

        private var itemRowCount: Int {
            let columns = content.scope.columns
            return (content.apps.count + columns - 1) / columns
        }

        private func sync() {
            let newApps = model.filteredApps
            let newQuery = model.searchText
            let newScope = model.scope
            let newScopeLoaded = model.isScopeLoaded
            let newPending = model.pendingConfirmation
            let newAliasesVersion = model.aliasesVersion
            let newHints = showsShortcutHints
            let newSort = model.processSort
            let newSelection = model.selection?.id

            let old = content
            let appsUnchanged = Content.sameApps(old.apps, newApps)
            let aliasesChanged = old.aliasesVersion != newAliasesVersion
            let contentChanged = !appsUnchanged
                || old.query != newQuery
                || old.scope != newScope
                || old.isScopeLoaded != newScopeLoaded
                || old.pendingConfirmation != newPending
                || old.showsShortcutHints != newHints
                || old.processSort != newSort
                || aliasesChanged
            let selectionChanged = selection != newSelection
            let width = scrollView.contentSize.width > 0 ? scrollView.contentSize.width : scrollView.bounds.width
            let widthChanged = width > 0 && abs(document.frame.width - width) > 0.5
            guard contentChanged || selectionChanged || widthChanged else { return }

            let oldSelection = selection
            let oldSelectionIndex = selectionIndex
            let modeChanged = old.scope.columns != newScope.columns
            let newAliases = aliasesChanged ? model.cachedAliases : old.aliases
            content = Content(
                apps: newApps, query: newQuery, scope: newScope, isScopeLoaded: newScopeLoaded,
                pendingConfirmation: newPending, aliasesVersion: newAliasesVersion, aliases: newAliases, showsShortcutHints: newHints, processSort: newSort
            )
            selection = newSelection
            selectionIndex = Self.findSelectionIndex(newSelection, in: newApps, columns: newScope.columns, hint: appsUnchanged ? oldSelectionIndex : nil)

            isSyncing = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)

            if old.scope != newScope {
                TextCache.shared.clear()
            }
            if modeChanged {
                if newScope.columns == 1 {
                    for row in visibleEmojiRows.values {
                        row.isHidden = true
                        spareEmojiRows.append(row)
                    }
                    visibleEmojiRows.removeAll(keepingCapacity: true)
                } else {
                    for row in visibleRows.values {
                        row.isHidden = true
                        spareRows.append(row)
                    }
                    visibleRows.removeAll(keepingCapacity: true)
                }
                document.setAccessibilityLabel(newScope.columns > 1 ? newScope.title : "Apps")
            }

            updateDocumentSize(width: width)
            let scrolled = (selectionChanged || old.query != newQuery || modeChanged) && scrollToSelection()

            if contentChanged || widthChanged || modeChanged {
                updateHeader()
                layoutVisibleRows(forceConfigure: true)
            } else if selectionChanged {
                if scrolled { layoutVisibleRows(forceConfigure: false) }
                configureSelectionChange(oldIndex: oldSelectionIndex, oldID: oldSelection, newIndex: selectionIndex)
            }

            CATransaction.commit()
            isSyncing = false
            if newApps.isEmpty || emptyView != nil { updateEmptyView() }
        }

        private func handleScroll() {
            guard !isSyncing, !document.isHidden else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layoutVisibleRows(forceConfigure: false)
            CATransaction.commit()
        }

        private func updateDocumentSize(width: CGFloat) {
            guard width > 0 else { return }
            let rows = itemRowCount
            contentHeight = rows == 0 && content.apps.isEmpty
                ? Self.headerSlot
                : Self.headerSlot + CGFloat(rows) * rowStep
            let frameHeight = max(scrollView.contentView.bounds.height, contentHeight)
            let newSize = NSSize(width: width, height: frameHeight)
            if document.frame.size != newSize {
                document.setFrameSize(newSize)
            }
            let headerFrame = NSRect(x: 0, y: PanelMetrics.rowSpacing / 2, width: width, height: PanelMetrics.headerHeight)
            if header.frame != headerFrame { header.frame = headerFrame }
        }

        private func updateHeader() {
            header.title = headerTitle
            header.sort = content.scope == .processes ? content.processSort : nil
        }

        private func layoutVisibleRows(forceConfigure: Bool) {
            let width = document.bounds.width
            guard width > 0 else { return }
            let rows = itemRowCount
            let isGrid = content.scope.columns > 1
            let visible = scrollView.contentView.bounds
            let step = rowStep
            let height = rowHeight
            let halfGap = PanelMetrics.rowSpacing / 2

            let first: Int
            let end: Int
            if rows == 0 {
                first = 0
                end = 0
            } else {
                first = max(0, Int(floor((visible.minY - Self.headerSlot) / step)))
                end = min(rows, max(first, Int(ceil((visible.maxY - Self.headerSlot) / step))))
            }

            if isGrid {
                offscreenKeys.removeAll(keepingCapacity: true)
                for key in visibleEmojiRows.keys where key < first || key >= end { offscreenKeys.append(key) }
                for key in offscreenKeys {
                    if let view = visibleEmojiRows.removeValue(forKey: key) {
                        view.isHidden = true
                        spareEmojiRows.append(view)
                    }
                }
                for rowIndex in first..<end {
                    let frame = NSRect(x: 0, y: Self.headerSlot + CGFloat(rowIndex) * step + halfGap, width: width, height: height)
                    if let view = visibleEmojiRows[rowIndex] {
                        if view.frame != frame { view.frame = frame }
                        if forceConfigure { configureEmojiRow(view, itemRow: rowIndex) }
                    } else {
                        let view = spareEmojiRows.popLast() ?? {
                            let row = EmojiRowView(columns: content.scope.columns) { [weak self] in self?.open($0) }
                            document.addSubview(row)
                            return row
                        }()
                        if view.frame != frame { view.frame = frame }
                        if view.isHidden { view.isHidden = false }
                        visibleEmojiRows[rowIndex] = view
                        configureEmojiRow(view, itemRow: rowIndex)
                    }
                }
            } else {
                offscreenKeys.removeAll(keepingCapacity: true)
                for key in visibleRows.keys where key < first || key >= end { offscreenKeys.append(key) }
                for key in offscreenKeys {
                    if let view = visibleRows.removeValue(forKey: key) {
                        view.isHidden = true
                        spareRows.append(view)
                    }
                }
                for rowIndex in first..<end {
                    let frame = NSRect(x: 0, y: Self.headerSlot + CGFloat(rowIndex) * step + halfGap, width: width, height: height)
                    if let view = visibleRows[rowIndex] {
                        if view.frame != frame { view.frame = frame }
                        if forceConfigure { configureResultRow(view, index: rowIndex) }
                    } else {
                        let view = spareRows.popLast() ?? {
                            let row = ResultRowView { [weak self] in self?.open($0) }
                            document.addSubview(row)
                            return row
                        }()
                        if view.frame != frame { view.frame = frame }
                        if view.isHidden { view.isHidden = false }
                        visibleRows[rowIndex] = view
                        configureResultRow(view, index: rowIndex)
                    }
                }
            }
        }

        private static func findSelectionIndex(_ id: AppEntry.ID?, in apps: [AppEntry], columns: Int, hint: Int?) -> Int? {
            guard let id else { return nil }
            if let hint {
                for candidate in [hint, hint + 1, hint - 1, hint + columns, hint - columns] where apps.indices.contains(candidate) && apps[candidate].id == id {
                    return candidate
                }
            }
            return apps.firstIndex { $0.id == id }
        }

        private func configureSelectionChange(oldIndex: Int?, oldID: AppEntry.ID?, newIndex: Int?) {
            let columns = content.scope.columns
            if columns > 1 {
                updateHeader()
                let oldRow = oldIndex.map { $0 / columns }
                let newRow = newIndex.map { $0 / columns }
                if let oldRow, let view = visibleEmojiRows[oldRow] {
                    view.updateSelection(selection)
                }
                if let newRow, newRow != oldRow, let view = visibleEmojiRows[newRow] {
                    view.updateSelection(selection)
                }
                return
            }
            if let oldIndex, let view = visibleRows[oldIndex] {
                configureResultRow(view, index: oldIndex)
            }
            if let newIndex, newIndex != oldIndex, let view = visibleRows[newIndex] {
                configureResultRow(view, index: newIndex)
            }
        }

        private func updateEmptyView() {
            emptyView?.removeFromSuperview()
            emptyView = nil
            document.isHidden = content.apps.isEmpty && (content.scope == .root ? !content.query.isEmpty : content.isScopeLoaded)
            guard document.isHidden else { return }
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

        private func configureEmojiRow(_ grid: EmojiRowView, itemRow: Int) {
            let start = itemRow * content.scope.columns
            let end = min(start + content.scope.columns, content.apps.count)
            grid.show(start < end ? content.apps[start..<end] : [], selection: selection)
        }

        private func configureResultRow(_ view: ResultRowView, index: Int) {
            guard content.apps.indices.contains(index) else { return }
            let app = content.apps[index]
            view.apply(
                app: app,
                chips: chips(for: app),
                shortcutHint: content.showsShortcutHints ? Self.digitHint(for: index) : nil,
                isSelected: app.id == selection,
                prompt: model.confirmationPrompt(for: app)
            )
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

        @discardableResult
        private func scrollToSelection() -> Bool {
            guard let index = selectionIndex else { return false }
            let clip = scrollView.contentView
            let row = index / content.scope.columns
            let step = rowStep
            let rowMidY = Self.headerSlot + CGFloat(row) * step + step / 2
            let limit = max(0, contentHeight + scrollView.contentInsets.bottom - clip.bounds.height)
            let target = NSPoint(x: 0, y: min(max(0, rowMidY - clip.bounds.height / 2), limit))
            guard target != clip.bounds.origin else { return false }
            clip.setBoundsOrigin(target)
            scrollView.reflectScrolledClipView(clip)
            return true
        }

        private func handleClick(at point: NSPoint, clicks: Int) {
            guard content.scope.columns == 1, point.y >= Self.headerSlot else { return }
            let index = Int((point.y - Self.headerSlot) / rowStep)
            guard content.apps.indices.contains(index) else { return }
            let app = content.apps[index]
            if clicks >= 2 {
                model.submit(app)
            } else {
                model.selection = app
            }
        }

        func open(_ app: AppEntry) { model.submit(app) }
    }
}

final class ResultsScrollView: NSScrollView {
    var onResize: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        if window != nil { onResize?() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onResize?() }
    }

    override func invalidateIntrinsicContentSize() {}
}

private final class ResultsDocumentView: NSView {
    var onClick: ((NSPoint, Int) -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    override func mouseDown(with event: NSEvent) {
        onClick?(convert(event.locationInWindow, from: nil), event.clickCount)
    }
}

/// Widths of the number columns in the process list, shared by its rows and its header.
private enum ProcessColumns {
    static let cpuWidth: CGFloat = 68
    static let memoryWidth: CGFloat = 80
}

/// The section label. In the process list it also names the number columns, which sort the list.
private final class HeaderView: NSView {
    private static let font = NSFont.preferredFont(forTextStyle: .caption1)

    private let labelLayer = CALayer()
    private let onSort: (ProcessSort) -> Void
    private var buttons: [(sort: ProcessSort, button: NSButton)] = []
    private var titleLine: TextLine?
    private var palette: RowPalette?
    private var currentScale: CGFloat = 2

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    var title = "" {
        didSet {
            guard title != oldValue else { return }
            titleLine = title.isEmpty ? nil : TextCache.shared.line(title, style: .header)
            layoutLabels()
            renderTitle()
        }
    }

    var sort: ProcessSort? {
        didSet { if sort != oldValue { updateButtons() } }
    }

    init(onSort: @escaping (ProcessSort) -> Void) {
        self.onSort = onSort
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(labelLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityLabel() -> String? { title.isEmpty ? nil : title }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutLabels()
        renderTitle()
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        palette = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderTitle()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        guard scale != currentScale else { return }
        currentScale = scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderTitle()
        CATransaction.commit()
    }

    private func layoutLabels() {
        let edge = bounds.maxX - PanelMetrics.content
        let columns = ProcessColumns.memoryWidth + ProcessColumns.cpuWidth
        if let titleLine {
            let size = titleLine.fittingSize(padding: .zero)
            let maxWidth = max(0, edge - (PanelMetrics.content + 2) - (sort == nil ? 0 : columns))
            let y = (bounds.height - size.height) / 2 - 1
            let frame = NSRect(x: PanelMetrics.content + 2, y: y, width: min(size.width, maxWidth), height: size.height)
            if labelLayer.frame != frame { labelLayer.frame = frame }
            if labelLayer.isHidden { labelLayer.isHidden = false }
        } else if !labelLayer.isHidden {
            labelLayer.isHidden = true
        }
        for (sort, button) in buttons {
            let width = sort == .cpu ? ProcessColumns.cpuWidth : ProcessColumns.memoryWidth
            button.frame = NSRect(x: edge - (sort == .cpu ? columns : width), y: -0.5, width: width, height: bounds.height)
        }
    }

    private func renderTitle() {
        guard let titleLine, !labelLayer.isHidden else { return }
        let p: RowPalette
        if let cached = palette, cached.generation == TextCache.shared.colorGeneration {
            p = cached
        } else {
            p = TextCache.shared.palette(for: effectiveAppearance)
            palette = p
        }
        let scale = window?.backingScaleFactor ?? currentScale
        currentScale = scale
        let img = TextCache.shared.image(
            text: title, line: titleLine, style: .header, color: p.headerText,
            width: labelLayer.bounds.width, padding: .zero, scale: scale
        )
        if labelLayer.contentsScale != scale { labelLayer.contentsScale = scale }
        if (labelLayer.contents as AnyObject?) !== (img as AnyObject?) { labelLayer.contents = img }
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

    func releaseTransientButtons() {
        guard sort == nil, !buttons.isEmpty else { return }
        for (_, button) in buttons { button.removeFromSuperview() }
        buttons.removeAll()
    }

    @objc private func sortByCPU() { onSort(.cpu) }
    @objc private func sortByMemory() { onSort(.memory) }
}

/// One row of the emoji grid, drawing its tiles as CALayers so scrolling and filtering avoid subview and tooltip churn.
private final class EmojiRowView: NSView, NSViewToolTipOwner {
    private let cells: [EmojiCell]
    private lazy var buttons = cells.indices.map { EmojiCellAccessibilityElement(row: self, column: $0) }
    private let onOpen: (AppEntry) -> Void
    private var normalColor: CGColor?
    private var selectedColor: CGColor?
    private var pressedColumn: Int?
    private var slotWidth: CGFloat = 0

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    init(columns: Int, onOpen: @escaping (AppEntry) -> Void) {
        self.onOpen = onOpen
        cells = (0..<columns).map { _ in EmojiCell() }
        super.init(frame: .zero)
        wantsLayer = true
        resolveColors()
        if let rootLayer = layer {
            for cell in cells {
                cell.applyColors(normal: normalColor, selected: selectedColor)
                rootLayer.addSublayer(cell.tileLayer)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ items: ArraySlice<AppEntry>, selection: AppEntry.ID?) {
        let cache = IconCache.shared
        let start = items.startIndex
        let end = items.endIndex
        for offset in 0..<cells.count {
            let index = start + offset
            let item = index < end ? items[index] : nil
            cells[offset].update(
                item: item,
                isSelected: item != nil && item?.id == selection,
                normal: normalColor,
                selected: selectedColor,
                cache: cache
            )
        }
    }

    func updateSelection(_ selection: AppEntry.ID?) {
        for cell in cells {
            let newSelected = cell.item != nil && cell.item?.id == selection
            cell.updateSelected(newSelected, normal: normalColor, selected: selectedColor)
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
        slotWidth = slot
        removeAllToolTips()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (column, cell) in cells.enumerated() {
            let rect = NSRect(x: row.minX + slot * CGFloat(column), y: row.midY - height / 2, width: slot - spacing, height: height)
            cell.setFrame(rect)
            addToolTip(rect, owner: self, userData: UnsafeMutableRawPointer(bitPattern: column + 1))
        }
        CATransaction.commit()
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let data else { return "" }
        let col = Int(bitPattern: data) - 1
        guard cells.indices.contains(col), let item = cells[col].item else { return "" }
        return item.name
    }

    private func column(at point: NSPoint) -> Int? {
        guard slotWidth > 0 else { return nil }
        let col = Int((point.x - PanelMetrics.edge) / slotWidth)
        guard cells.indices.contains(col), cells[col].item != nil, cells[col].frame.contains(point) else { return nil }
        return col
    }

    override func mouseDown(with event: NSEvent) {
        pressedColumn = column(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedColumn = nil }
        guard let pressed = pressedColumn,
              column(at: convert(event.locationInWindow, from: nil)) == pressed,
              let item = cells[pressed].item else { return }
        onOpen(item)
    }

    override func accessibilityChildren() -> [Any]? {
        var elements: [EmojiCellAccessibilityElement] = []
        elements.reserveCapacity(cells.count)
        for (col, cell) in cells.enumerated() where cell.item != nil {
            elements.append(buttons[col])
        }
        return elements
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard Thread.isMainThread else { return super.accessibilityHitTest(point) }
        nonisolated(unsafe) var hit: EmojiCellAccessibilityElement?
        MainActor.assumeIsolated {
            guard let window else { return }
            let local = convert(window.convertPoint(fromScreen: point), from: nil)
            if let col = column(at: local) { hit = buttons[col] }
        }
        return hit ?? super.accessibilityHitTest(point)
    }

    fileprivate func accessibilityLabel(for column: Int) -> String? {
        cells.indices.contains(column) ? cells[column].item?.name : nil
    }

    fileprivate func isAccessibilitySelected(for column: Int) -> Bool {
        cells.indices.contains(column) ? cells[column].isSelected : false
    }

    fileprivate func accessibilityScreenFrame(for column: Int) -> NSRect {
        guard cells.indices.contains(column), let window else { return .zero }
        return window.convertToScreen(convert(cells[column].frame, to: nil))
    }

    fileprivate func performPress(for column: Int) -> Bool {
        guard cells.indices.contains(column), let item = cells[column].item else { return false }
        onOpen(item)
        return true
    }

    private func resolveColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            selectedColor = NSColor.controlAccentColor.cgColor
            normalColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        }
    }
}

private final class EmojiCellAccessibilityElement: NSAccessibilityElement {
    private weak var row: EmojiRowView?
    private let column: Int

    init(row: EmojiRowView, column: Int) {
        self.row = row
        self.column = column
        super.init()
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    override func accessibilityParent() -> Any? { row }
    override func accessibilityLabel() -> String? {
        guard Thread.isMainThread else { return nil }
        return MainActor.assumeIsolated { [row, column] in row?.accessibilityLabel(for: column) }
    }

    override func isAccessibilitySelected() -> Bool {
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated { [row, column] in row?.isAccessibilitySelected(for: column) ?? false }
    }

    override func accessibilityFrame() -> NSRect {
        guard Thread.isMainThread else { return .zero }
        return MainActor.assumeIsolated { [row, column] in row?.accessibilityScreenFrame(for: column) ?? .zero }
    }

    override func accessibilityPerformPress() -> Bool {
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated { [row, column] in row?.performPress(for: column) ?? false }
    }
}

@MainActor
private final class EmojiCell {
    private static let iconSize = 38
    let tileLayer = CALayer()
    private let icon = CALayer()
    var item: AppEntry?
    var isSelected = false
    var frame: NSRect = .zero

    init() {
        tileLayer.cornerRadius = PanelMetrics.highlightRadius
        tileLayer.isHidden = true
        tileLayer.addSublayer(icon)
    }

    func setFrame(_ rect: NSRect) {
        frame = rect
        if tileLayer.frame != rect { tileLayer.frame = rect }
        let side = CGFloat(Self.iconSize)
        let iconFrame = NSRect(x: (rect.width - side) / 2, y: (rect.height - side) / 2, width: side, height: side)
        if icon.frame != iconFrame { icon.frame = iconFrame }
    }

    func update(item newItem: AppEntry?, isSelected newSelected: Bool, normal: CGColor?, selected: CGColor?, cache: IconCache) {
        if item?.id != newItem?.id {
            item = newItem
            icon.contents = newItem?.snippet.flatMap { cache.emoji($0.text, points: Self.iconSize) }
            tileLayer.isHidden = newItem == nil
        }
        updateSelected(newSelected, normal: normal, selected: selected)
    }

    func updateSelected(_ newSelected: Bool, normal: CGColor?, selected: CGColor?) {
        if isSelected != newSelected {
            isSelected = newSelected
            tileLayer.backgroundColor = newSelected ? selected : normal
        }
    }

    func applyColors(normal: CGColor?, selected: CGColor?) {
        tileLayer.backgroundColor = isSelected ? selected : normal
    }
}

private final class ResultRowView: NSView {
    private static let chipPadding = NSSize(width: 8, height: 3)
    private static let hintPadding = NSSize(width: 9, height: 4)

    private let onOpen: (AppEntry) -> Void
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

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    init(onOpen: @escaping (AppEntry) -> Void) {
        self.onOpen = onOpen
        super.init(frame: .zero)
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

    override func accessibilityLabel() -> String? {
        guard let app else { return nil }
        return [
            app.name, detailString, cpuString.map { "CPU \($0)" },
            memoryString.map { "Memory \($0)" }, noteString, app.source?.name == noteString ? nil : app.source?.name,
        ].compactMap(\.self).joined(separator: ", ")
    }

    override func isAccessibilitySelected() -> Bool { isSelected }

    override func accessibilityPerformPress() -> Bool {
        guard let app else { return false }
        onOpen(app)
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
        }

        var needsLayout = false
        var needsRender = selectionChanged

        if !sameApp {
            let img = newApp.hasIcon ? IconCache.shared.icon(for: newApp.iconURL, points: Int(PanelMetrics.iconSize)) : nil
            if (icon.contents as AnyObject?) !== (img as AnyObject?) { icon.contents = img }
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

            let n = newApp.note
            noteString = n
            noteLine = n.map { cache.line($0, style: .note) }

            if let source = newApp.source {
                let img = IconCache.shared.icon(for: source.iconURL, points: 16)
                if (sourceIcon.contents as AnyObject?) !== (img as AnyObject?) { sourceIcon.contents = img }
                hasSourceIcon = true
            } else if hasSourceIcon {
                sourceIcon.contents = nil
                hasSourceIcon = false
            }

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
                if chipLayers[i].isHidden != hidden {
                    chipLayers[i].isHidden = hidden
                    if hidden { chipLayers[i].contents = nil }
                }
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
                hintLayer?.contents = nil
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
        if highlight.frame != row { highlight.frame = row }
        let iconSize = PanelMetrics.iconSize
        let iconFrame = NSRect(x: PanelMetrics.content, y: row.midY - iconSize / 2, width: iconSize, height: iconSize)
        if icon.frame != iconFrame { icon.frame = iconFrame }

        let edge = bounds.maxX - PanelMetrics.content
        var trailing = edge
        let hasHint = hintLine != nil

        if hasHint, let hintLayer, let hintLine {
            let size = hintLine.fittingSize(padding: Self.hintPadding)
            let f = NSRect(x: edge - size.width, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
            if hintLayer.frame != f { hintLayer.frame = f }
            trailing = f.minX - 8
            if !sourceIcon.isHidden { sourceIcon.isHidden = true; sourceIcon.contents = nil }
            if !noteLayer.isHidden { noteLayer.isHidden = true; noteLayer.contents = nil }
            if !cpuLayer.isHidden { cpuLayer.isHidden = true; cpuLayer.contents = nil }
            if !memoryLayer.isHidden { memoryLayer.isHidden = true; memoryLayer.contents = nil }
        } else {
            if let memoryLine, let cpuLine {
                let memSize = memoryLine.fittingSize(padding: .zero)
                let mf = NSRect(x: edge - memSize.width, y: bounds.midY - memSize.height / 2, width: memSize.width, height: memSize.height)
                if memoryLayer.frame != mf { memoryLayer.frame = mf }
                let cpuSize = cpuLine.fittingSize(padding: .zero)
                let cf = NSRect(x: edge - ProcessColumns.memoryWidth - cpuSize.width, y: bounds.midY - cpuSize.height / 2, width: cpuSize.width, height: cpuSize.height)
                if cpuLayer.frame != cf { cpuLayer.frame = cf }
                if memoryLayer.isHidden { memoryLayer.isHidden = false }
                if cpuLayer.isHidden { cpuLayer.isHidden = false }
                trailing = edge - ProcessColumns.memoryWidth - ProcessColumns.cpuWidth
            } else {
                if !memoryLayer.isHidden { memoryLayer.isHidden = true; memoryLayer.contents = nil }
                if !cpuLayer.isHidden { cpuLayer.isHidden = true; cpuLayer.contents = nil }
            }

            if hasSourceIcon {
                let sf = NSRect(x: trailing - 16, y: row.midY - 8, width: 16, height: 16)
                if sourceIcon.frame != sf { sourceIcon.frame = sf }
                if sourceIcon.isHidden { sourceIcon.isHidden = false }
                trailing -= 24
            } else if !sourceIcon.isHidden {
                sourceIcon.isHidden = true
                sourceIcon.contents = nil
            }

            if let noteLine {
                let nSize = noteLine.fittingSize(padding: .zero)
                let nf = NSRect(x: trailing - nSize.width, y: bounds.midY - nSize.height / 2, width: nSize.width, height: nSize.height)
                if noteLayer.frame != nf { noteLayer.frame = nf }
                if noteLayer.isHidden { noteLayer.isHidden = false }
                trailing = nf.minX - 8
            } else if !noteLayer.isHidden {
                noteLayer.isHidden = true
                noteLayer.contents = nil
            }
        }

        for i in stride(from: chips.count - 1, through: 0, by: -1) {
            let size = chipLines[i].fittingSize(padding: Self.chipPadding)
            let cf = NSRect(x: trailing - size.width, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
            if chipLayers[i].frame != cf { chipLayers[i].frame = cf }
            trailing = cf.minX - 4
        }

        let x = app?.hasIcon == false ? PanelMetrics.content : PanelMetrics.text
        if let nameLine {
            let size = nameLine.fittingSize(padding: .zero)
            let nf = NSRect(x: x, y: row.midY - size.height / 2, width: min(size.width, max(0, trailing - 8 - x)), height: size.height)
            if nameLayer.frame != nf { nameLayer.frame = nf }
            if nameLayer.isHidden { nameLayer.isHidden = false }
        } else if !nameLayer.isHidden {
            nameLayer.isHidden = true
            nameLayer.contents = nil
        }

        if let detailLine {
            let detailSize = detailLine.fittingSize(padding: .zero)
            let detailX = nameLayer.frame.maxX + 8
            let avail = max(0, trailing - 8 - detailX)
            let df = NSRect(x: detailX, y: row.midY - detailSize.height / 2, width: min(detailSize.width, avail), height: detailSize.height)
            if detailLayer.frame != df { detailLayer.frame = df }
            let hide = avail <= 0
            if detailLayer.isHidden != hide {
                detailLayer.isHidden = hide
                if hide { detailLayer.contents = nil }
            }
        } else if !detailLayer.isHidden {
            detailLayer.isHidden = true
            detailLayer.contents = nil
        }
    }

    private func setLayerImage(_ layer: CALayer, _ image: CGImage?, scale: CGFloat) {
        if layer.contentsScale != scale { layer.contentsScale = scale }
        if (layer.contents as AnyObject?) !== (image as AnyObject?) { layer.contents = image }
    }

    private func renderTexts() {
        let p = resolvedPalette()
        let scale = window?.backingScaleFactor ?? currentScale
        currentScale = scale
        let cache = TextCache.shared

        let primary = isSelected ? p.primarySelected : p.primaryNormal
        let secondary = isSelected ? p.secondarySelected : p.secondaryNormal

        if let nameString, let nameLine, !nameLayer.isHidden {
            setLayerImage(nameLayer, cache.image(
                text: nameString, line: nameLine, style: .name, color: primary,
                width: nameLayer.bounds.width, padding: .zero, scale: scale
            ), scale: scale)
        }
        if let detailString, let detailLine, !detailLayer.isHidden {
            setLayerImage(detailLayer, cache.image(
                text: detailString, line: detailLine, style: .detail, color: secondary,
                width: detailLayer.bounds.width, padding: .zero, scale: scale
            ), scale: scale)
        }
        if let noteString, let noteLine, !noteLayer.isHidden {
            setLayerImage(noteLayer, cache.image(
                text: noteString, line: noteLine, style: .note, color: isSelected ? p.tertiarySelected : p.tertiaryNormal,
                width: noteLayer.bounds.width, padding: .zero, scale: scale
            ), scale: scale)
        }
        if let cpuString, let cpuLine, !cpuLayer.isHidden {
            setLayerImage(cpuLayer, cache.image(
                text: cpuString, line: cpuLine, style: .note, color: secondary,
                width: cpuLayer.bounds.width, padding: .zero, scale: scale
            ), scale: scale)
        }
        if let memoryString, let memoryLine, !memoryLayer.isHidden {
            setLayerImage(memoryLayer, cache.image(
                text: memoryString, line: memoryLine, style: .note, color: secondary,
                width: memoryLayer.bounds.width, padding: .zero, scale: scale
            ), scale: scale)
        }
        for i in 0..<chips.count {
            let layer = chipLayers[i]
            setLayerImage(layer, cache.image(
                text: chips[i], line: chipLines[i], style: .chip, color: secondary,
                width: layer.bounds.width, padding: Self.chipPadding, scale: scale
            ), scale: scale)
        }
        if let shortcutHint, let hintLine, let hintLayer, !hintLayer.isHidden {
            setLayerImage(hintLayer, cache.image(
                text: "⌘ \(shortcutHint)", line: hintLine, style: .hint, color: primary,
                width: hintLayer.bounds.width, padding: Self.hintPadding, scale: scale
            ), scale: scale)
        }
    }
}

@MainActor
private enum TextStyle: UInt8, Hashable {
    case name, detail, note, chip, hint, header

    var font: NSFont {
        switch self {
        case .name: Self.nameFont
        case .detail: Self.detailFont
        case .note: Self.noteFont
        case .chip: Self.chipFont
        case .hint: Self.hintFont
        case .header: Self.headerFont
        }
    }

    var attributes: [NSAttributedString.Key: Any] {
        switch self {
        case .name: Self.nameAttrs
        case .detail: Self.detailAttrs
        case .note: Self.noteAttrs
        case .chip: Self.chipAttrs
        case .hint: Self.hintAttrs
        case .header: Self.headerAttrs
        }
    }

    private static let nameFont = NSFont.systemFont(ofSize: 15)
    private static let detailFont = NSFont.systemFont(ofSize: 13)
    private static let noteFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private static let chipFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let hintFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private static let headerFont = NSFont.preferredFont(forTextStyle: .caption1)

    private static let colorKey = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)
    private static let nameAttrs: [NSAttributedString.Key: Any] = [.font: nameFont, colorKey: true]
    private static let detailAttrs: [NSAttributedString.Key: Any] = [.font: detailFont, colorKey: true]
    private static let noteAttrs: [NSAttributedString.Key: Any] = [.font: noteFont, colorKey: true]
    private static let chipAttrs: [NSAttributedString.Key: Any] = [.font: chipFont, colorKey: true]
    private static let hintAttrs: [NSAttributedString.Key: Any] = [.font: hintFont, colorKey: true]
    private static let headerAttrs: [NSAttributedString.Key: Any] = [.font: headerFont, colorKey: true]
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
    let tertiarySelected: ResolvedColor
    let tertiaryNormal: ResolvedColor
    let headerText: ResolvedColor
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
    private var bitmaps: [BitmapKey: (image: CGImage, bytes: Int, tick: UInt64)] = [:]
    private var bitmapBytes = 0
    private var tick: UInt64 = 0
    private var palettes: [NSAppearance.Name: RowPalette] = [:]
    private(set) var colorGeneration = 0

    /// LRU byte cap keeps the typing working set hot while bounding scroll and scope footprint.
    private static let maxBitmapBytes = 2_200_000

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.palettes.removeAll()
                self?.bitmaps.removeAll()
                self?.bitmapBytes = 0
                self?.colorGeneration &+= 1
            }
        }
    }

    func clear() {
        lines.removeAll()
        bitmaps.removeAll()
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
                tertiarySelected: Self.resolve(selectedPrimary.withAlphaComponent(0.75)),
                tertiaryNormal: Self.resolve(normalPrimary.withAlphaComponent(0.45)),
                headerText: Self.resolve(normalPrimary.withAlphaComponent(0.55)),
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
        if var cached = bitmaps[key] {
            tick &+= 1
            cached.tick = tick
            bitmaps[key] = cached
            return cached.image
        }

        let size = line.fittingSize(padding: padding)
        let drawWidth = min(size.width, width)
        let pxW = max(1, Int(ceil(drawWidth * scale)))
        let pxH = max(1, Int(ceil(size.height * scale)))
        let bytesPerRow = pxW * 4
        let bytes = bytesPerRow * pxH
        guard let context = CGContext(
            data: nil, width: pxW, height: pxH, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: Self.colorSpace, bitmapInfo: Self.bitmapInfo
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
        tick &+= 1
        bitmaps[key] = (image, bytes, tick)
        bitmapBytes += bytes
        if bitmapBytes > Self.maxBitmapBytes {
            let target = Self.maxBitmapBytes * 3 / 4
            let ordered = bitmaps.sorted { $0.value.tick < $1.value.tick }
            for (oldKey, entry) in ordered {
                guard bitmapBytes > target else { break }
                bitmaps.removeValue(forKey: oldKey)
                bitmapBytes -= entry.bytes
            }
        }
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
