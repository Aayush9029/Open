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
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private static let headerHeight: CGFloat = 26
        private static let rowHeight: CGFloat = 38
        private static let gridRowHeight: CGFloat = 70

        let scrollView = ResultsScrollView()
        private let table = ResultsTableView()
        private let model: LauncherModel
        private var content = Content(apps: [], query: "", scope: .root, isScopeLoaded: false, aliases: [:], showsShortcutHints: false)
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
            table.intercellSpacing = NSSize(width: 0, height: 2)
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
            scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 84, right: 0)
        }

        private func sync() {
            let new = Content(
                apps: model.filteredApps,
                query: model.searchText,
                scope: model.scope,
                isScopeLoaded: model.isScopeLoaded,
                pendingConfirmation: model.pendingConfirmation,
                aliases: model.appAliases,
                showsShortcutHints: showsShortcutHints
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
                .padding(.horizontal, 18)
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
            case let header as NSTextField:
                header.stringValue = headerTitle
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
            if row == 0 { return Self.headerHeight }
            return content.scope.columns > 1 ? Self.gridRowHeight : Self.rowHeight
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let isGrid = content.scope.columns > 1
            let identifier = NSUserInterfaceItemIdentifier(row == 0 ? "header" : isGrid ? "grid" : "row")
            let view = tableView.makeView(withIdentifier: identifier, owner: nil) ?? {
                let view: NSView = row == 0 ? HeaderLabel.make() : isGrid ? EmojiRowView(columns: content.scope.columns) : ResultRowView()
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

private final class HeaderLabel: NSTextField {
    static func make() -> HeaderLabel {
        let label = HeaderLabel(labelWithString: "")
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = .secondaryLabelColor
        return label
    }

    override class var cellClass: AnyClass? {
        get { HeaderCell.self }
        set {}
    }
}

private final class HeaderCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        rect.insetBy(dx: 24, dy: 6)
    }
}

/// One row of the emoji grid, with a square cell for each emoji.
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
        let row = bounds.insetBy(dx: 12, dy: 0)
        let slot = row.width / CGFloat(cells.count)
        let side = min(slot, row.height)
        for (column, cell) in cells.enumerated() {
            cell.frame = NSRect(x: row.minX + slot * CGFloat(column) + (slot - side) / 2, y: row.midY - side / 2, width: side, height: side)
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
        layer?.cornerRadius = 14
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
    private static let sourceFont = NSFont.systemFont(ofSize: 12)
    private static let detailFont = NSFont.systemFont(ofSize: 13)
    private static let chipFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let hintFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    private let highlight = CALayer()
    private let icon = CALayer()
    private let name = TextLayer()
    private let detail = TextLayer()
    private let sourceIcon = CALayer()
    private let sourceName = TextLayer()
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
        highlight.cornerRadius = 10
        highlight.isHidden = true
        [highlight, icon, name, detail, sourceIcon, sourceName].forEach { layer?.addSublayer($0) }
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
            icon.contents = IconCache.shared.icon(for: content.app.iconURL, points: 22)
            setAccessibilityLabel([content.app.name, content.app.detail, content.app.source?.name].compactMap(\.self).joined(separator: ", "))
        }
        if content.app != old?.app || content.prompt != old?.prompt {
            name.text = TextLine(content.app.name, font: Self.nameFont)
            detail.text = (content.prompt ?? content.app.detail).map { TextLine($0, font: Self.detailFont) }
            let source = content.app.source
            sourceName.text = source.map { TextLine($0.name, font: Self.sourceFont) }
            sourceIcon.contents = source.flatMap { IconCache.shared.icon(for: $0.iconURL, points: 16) }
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
        badge.backgroundColor = NSColor.white.withAlphaComponent(fill).cgColor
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
            sourceName.color = secondary.cgColor
            detail.color = secondary.cgColor
            for chip in chips { chip.color = secondary.cgColor }
        }
    }

    private func layoutLayers() {
        let row = bounds.insetBy(dx: 8, dy: 0)
        highlight.frame = row
        icon.frame = NSRect(x: row.minX + 12, y: row.midY - 11, width: 22, height: 22)

        var trailing = row.maxX - 12
        // The ⌘-digit badge takes the same place while it shows.
        let showsSource = sourceName.text != nil && hint == nil
        sourceIcon.isHidden = !showsSource
        sourceName.isHidden = !showsSource
        if showsSource {
            place(sourceName, trailing: trailing)
            sourceIcon.frame = NSRect(x: sourceName.frame.minX - 20, y: row.midY - 8, width: 16, height: 16)
            trailing = sourceIcon.frame.minX - 8
        }
        for chip in chips.reversed() {
            place(chip, trailing: trailing)
            trailing = chip.frame.minX - 4
        }
        let size = name.fittingSize
        let x = row.minX + 46
        name.frame = NSRect(x: x, y: row.midY - size.height / 2, width: min(size.width, max(0, trailing - 8 - x)), height: size.height)
        let detailSize = detail.fittingSize
        let detailX = name.frame.maxX + 8
        detail.frame = NSRect(
            x: detailX, y: row.midY - detailSize.height / 2,
            width: min(detailSize.width, max(0, trailing - 8 - detailX)), height: detailSize.height
        )
        if let hint { place(hint, trailing: row.maxX - 10) }

        let scale = window?.backingScaleFactor ?? 2
        for layer in [name, detail, sourceName, hint].compactMap(\.self) + chips { layer.contentsScale = scale }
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
