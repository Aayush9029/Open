import AppKit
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

    fileprivate struct Content: Equatable {
        var apps: [AppEntry]
        var query: String
        var scope: Scope
        var isScopeLoaded: Bool
        var pendingConfirmation: AppEntry.ID?
        var aliases: [String: [String]]
        var showsShortcutHints: Bool
        var processSort: ProcessSort
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let scrollView = ResultsScrollView()
        private let table = ResultsTableView()
        private let model: LauncherModel
        private var content = Content(apps: [], query: "", scope: .root, isScopeLoaded: false, aliases: [:], showsShortcutHints: false, processSort: .cpu)
        private var selection: AppEntry.ID?
        private var emptyView: NSView?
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
        }

        private func sync() {
            let new = Content(
                apps: model.filteredApps,
                query: model.searchText,
                scope: model.scope,
                isScopeLoaded: model.isScopeLoaded,
                pendingConfirmation: model.pendingConfirmation,
                aliases: model.appAliases,
                showsShortcutHints: showsShortcutHints,
                processSort: model.processSort
            )
            let newSelection = model.selection?.id
            let old = content
            let selectionChanged = selection != newSelection
            guard old != new || selectionChanged else { return }
            content = new
            selection = newSelection
            // Layout can run inside SwiftUI's animation group, which would animate the table's height.
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            NSAnimationContext.current.allowsImplicitAnimation = false
            if old.scope.columns != new.scope.columns {
                table.reloadData()
            } else if old.apps.count != new.apps.count {
                table.noteNumberOfRowsChanged()
            }
            configureVisibleRows()
            if selectionChanged || old.query != new.query { scrollToSelection() }
            NSAnimationContext.endGrouping()
            if new.apps.isEmpty || emptyView != nil { updateEmptyView() }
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
                view.content = .init(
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
            guard let bundleID = app.bundleID, let aliases = content.aliases[bundleID] else { return [] }
            guard let matched = model.matchedAlias(for: app, query: content.query) else {
                return Array(aliases.prefix(3))
            }
            return Array(([matched] + aliases.filter { $0 != matched }).prefix(3))
        }

        /// Rows 1–9 map to ⌘1–⌘9; the tenth row takes ⌘0, matching the digit order on the keyboard.
        private static func digitHint(for index: Int) -> String? {
            index < 10 ? "\((index + 1) % 10)" : nil
        }

        private func scrollToSelection() {
            guard let index = content.apps.firstIndex(where: { $0.id == selection }) else { return }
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

    init(columns: Int) {
        cells = (0..<columns).map { _ in EmojiCell() }
        super.init(frame: .zero)
        cells.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ items: ArraySlice<AppEntry>, selection: AppEntry.ID?) {
        for (offset, cell) in cells.enumerated() {
            let index = items.startIndex + offset
            cell.item = items.indices.contains(index) ? items[index] : nil
            cell.isSelected = cell.item != nil && cell.item?.id == selection
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let row = bounds.insetBy(dx: PanelMetrics.edge, dy: 0)
        let spacing = PanelMetrics.gridSpacing
        let slot = (row.width + spacing) / CGFloat(cells.count)
        let height = row.height + PanelMetrics.rowSpacing - spacing
        for (column, cell) in cells.enumerated() {
            cell.frame = NSRect(x: row.minX + slot * CGFloat(column), y: row.midY - height / 2, width: slot - spacing, height: height)
        }
    }
}

private final class EmojiCell: NSView {
    private static let iconSize = 38
    private let icon = CALayer()

    var item: AppEntry? {
        didSet {
            guard item != oldValue else { return }
            withoutActions { icon.contents = item.flatMap { IconCache.shared.icon(for: $0.iconURL, points: Self.iconSize) } }
            isHidden = item == nil
            toolTip = item?.name
            setAccessibilityLabel(item?.name)
        }
    }

    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            withoutActions(updateColors)
            setAccessibilitySelected(isSelected)
        }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PanelMetrics.highlightRadius
        layer?.addSublayer(icon)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let side = CGFloat(Self.iconSize)
        withoutActions { icon.frame = NSRect(x: (newSize.width - side) / 2, y: (newSize.height - side) / 2, width: side, height: side) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        withoutActions(updateColors)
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

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (isSelected ? NSColor.controlAccentColor : .labelColor.withAlphaComponent(0.06)).cgColor
        }
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

private final class ResultRowView: NSView {
    struct Content: Equatable {
        let app: AppEntry
        let chips: [String]
        let shortcutHint: String?
        let isSelected: Bool
        let prompt: String?
    }

    private static let nameFont = NSFont.systemFont(ofSize: 15)
    private static let noteFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private static let detailFont = NSFont.systemFont(ofSize: 13)
    private static let chipFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let hintFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    private let highlight = CALayer()
    private let icon = CALayer()
    private let name = TextLayer()
    private let detail = TextLayer()
    private let sourceIcon = CALayer()
    private let note = TextLayer()
    private let cpu = TextLayer()
    private let memory = TextLayer()
    private var chips: [TextLayer] = []
    private var hint: TextLayer?

    var content: Content? {
        didSet {
            guard content != oldValue, let content else { return }
            withoutActions { apply(content, old: oldValue) }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        highlight.cornerRadius = PanelMetrics.highlightRadius
        highlight.isHidden = true
        [highlight, icon, name, detail, sourceIcon, note, cpu, memory].forEach { layer?.addSublayer($0) }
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
        withoutActions(layoutLayers)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        withoutActions(layoutLayers)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        withoutActions(updateColors)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let table = enclosingScrollView?.documentView as? NSTableView,
              let coordinator = table.delegate as? ResultsTable.Coordinator,
              let app = content?.app else { return false }
        coordinator.open(app)
        return true
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func apply(_ content: Content, old: Content?) {
        if content.isSelected != old?.isSelected {
            highlight.isHidden = !content.isSelected
            setAccessibilitySelected(content.isSelected)
            updateColors()
        }
        var needsLayout = false
        if content.app != old?.app {
            icon.contents = IconCache.shared.icon(for: content.app.iconURL, points: Int(PanelMetrics.iconSize))
        }
        if content.app != old?.app || content.prompt != old?.prompt {
            name.text = TextLine(content.app.name, font: Self.nameFont)
            detail.text = (content.prompt ?? content.app.subtitle).map { TextLine($0, font: Self.detailFont) }
            let process = content.app.item?.process
            cpu.text = process.map { TextLine($0.cpuText, font: Self.noteFont) }
            memory.text = process.map { TextLine($0.memoryText, font: Self.noteFont) }
            note.text = content.app.snippet?.note.map { TextLine($0, font: Self.noteFont) }
            sourceIcon.contents = content.app.source.flatMap { IconCache.shared.icon(for: $0.iconURL, points: 16) }
            setAccessibilityLabel([
                content.app.name, content.prompt ?? content.app.subtitle, process.map { "CPU \($0.cpuText)" },
                process.map { "Memory \($0.memoryText)" }, content.app.snippet?.note, content.app.source?.name,
            ].compactMap(\.self).joined(separator: ", "))
            needsLayout = true
        }
        if content.chips != old?.chips ?? [] {
            chips.forEach { $0.removeFromSuperlayer() }
            chips = content.chips.map { badge($0, font: Self.chipFont, fill: 0.1, padding: NSSize(width: 8, height: 3)) }
            needsLayout = true
        }
        if content.shortcutHint != old?.shortcutHint {
            hint?.removeFromSuperlayer()
            hint = content.shortcutHint.map {
                badge("⌘ \($0)", font: Self.hintFont, fill: 0.16, padding: NSSize(width: 9, height: 4))
            }
            hint?.cornerRadius = 6
            needsLayout = true
        }
        if needsLayout {
            updateColors()
            layoutLayers()
        }
    }

    private func badge(_ text: String, font: NSFont, fill: CGFloat, padding: NSSize) -> TextLayer {
        let badge = TextLayer()
        badge.text = TextLine(text, font: font)
        badge.padding = padding
        badge.fill = fill
        badge.cornerRadius = badge.fittingSize.height / 2
        layer?.addSublayer(badge)
        return badge
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isSelected = content?.isSelected == true
            let primary: NSColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
            // The secondary label color fades into the glass over a dark wallpaper.
            let secondary = isSelected ? primary : NSColor.labelColor.withAlphaComponent(0.65)
            highlight.backgroundColor = NSColor.controlAccentColor.cgColor
            name.color = primary.cgColor
            hint?.color = primary.cgColor
            for text in [detail, note, cpu, memory] + chips { text.color = secondary.cgColor }
            for badge in chips + [hint].compactMap(\.self) {
                badge.backgroundColor = primary.withAlphaComponent(badge.fill).cgColor
            }
        }
    }

    private func layoutLayers() {
        let row = bounds.insetBy(dx: PanelMetrics.edge, dy: 0)
        highlight.frame = row
        let iconSize = PanelMetrics.iconSize
        icon.frame = NSRect(x: PanelMetrics.content, y: row.midY - iconSize / 2, width: iconSize, height: iconSize)

        let edge = bounds.maxX - PanelMetrics.content
        var trailing = edge
        // The ⌘-digit badge takes the same place while it shows.
        for layer in [sourceIcon, note, cpu, memory] { layer.isHidden = hint != nil }
        if let hint {
            place(hint, trailing: edge)
            trailing = hint.frame.minX - 8
        } else {
            if memory.text != nil {
                place(memory, trailing: edge)
                place(cpu, trailing: edge - ProcessColumns.memoryWidth)
                trailing = edge - ProcessColumns.memoryWidth - ProcessColumns.cpuWidth
            }
            if sourceIcon.contents != nil {
                sourceIcon.frame = NSRect(x: trailing - 16, y: row.midY - 8, width: 16, height: 16)
                trailing -= 24
            }
            if note.text != nil {
                place(note, trailing: trailing)
                trailing = note.frame.minX - 8
            }
        }
        for chip in chips.reversed() {
            place(chip, trailing: trailing)
            trailing = chip.frame.minX - 4
        }
        let size = name.fittingSize
        let x = PanelMetrics.text
        name.frame = NSRect(x: x, y: row.midY - size.height / 2, width: min(size.width, max(0, trailing - 8 - x)), height: size.height)
        let detailSize = detail.fittingSize
        let detailX = name.frame.maxX + 8
        detail.frame = NSRect(
            x: detailX, y: row.midY - detailSize.height / 2,
            width: min(detailSize.width, max(0, trailing - 8 - detailX)), height: detailSize.height
        )

        let scale = window?.backingScaleFactor ?? 2
        for layer in [name, detail, note, cpu, memory, hint].compactMap(\.self) + chips { layer.contentsScale = scale }
    }

    private func place(_ badge: TextLayer, trailing: CGFloat) {
        let size = badge.fittingSize
        badge.frame = NSRect(x: trailing - size.width, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }
}

/// A layer exactly as large as its text, so changing a name redraws and uploads very few pixels.
private final class TextLayer: CALayer {
    var text: TextLine? { didSet { setNeedsDisplay() } }
    var padding = NSSize.zero
    /// Opacity of the background of a badge.
    var fill: CGFloat = 0
    var color: CGColor? { didSet { if color != oldValue { setNeedsDisplay() } } }

    var fittingSize: NSSize {
        guard let text else { return .zero }
        return NSSize(
            width: ceil(text.width) + padding.width * 2,
            height: ceil(text.ascent + text.descent) + padding.height * 2
        )
    }

    override init() {
        super.init()
        contentsFormat = .RGBA8Uint
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(in context: CGContext) {
        guard let text, let color else { return }
        context.setFillColor(color)
        context.textPosition = CGPoint(x: padding.width, y: padding.height + ceil(text.descent))
        text.draw(maxWidth: bounds.width - padding.width * 2, in: context)
    }
}

/// A typeset line kept between draws. Takes its color from the context so appearance changes apply.
private struct TextLine {
    let line: CTLine
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    static func attributes(_ font: NSFont) -> [NSAttributedString.Key: Any] {
        [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
    }

    init(_ string: NSAttributedString) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        line = CTLineCreateWithAttributedString(string)
        width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        self.ascent = ascent
        self.descent = descent
    }

    init(_ text: String, font: NSFont) {
        self.init(NSAttributedString(string: text, attributes: Self.attributes(font)))
    }

    func draw(maxWidth: CGFloat, in context: CGContext) {
        guard width > maxWidth else { return CTLineDraw(line, context) }
        let ellipsis = CTLineCreateWithAttributedString(
            NSAttributedString(string: "…", attributes: Self.attributes(.systemFont(ofSize: 15)))
        )
        guard let truncated = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, ellipsis) else { return }
        CTLineDraw(truncated, context)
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
