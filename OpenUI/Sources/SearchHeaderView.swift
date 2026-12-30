import AppKit
import OpenKit

final class SearchHeaderView: NSView {
    private let model: LauncherModel
    private let searchIconView: NSImageView
    private let backButton: NSButton
    let searchField: ModelTextField
    private let fieldDelegate: SearchFieldDelegate
    private var showingBack = false

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    init(
        model: LauncherModel,
        onSubmit: @escaping () -> Void,
        onMove: @escaping (Int) -> Bool,
        onDelete: @escaping () -> Bool,
        onEscape: @escaping () -> Bool
    ) {
        self.model = model
        self.fieldDelegate = SearchFieldDelegate(
            model: model,
            onSubmit: onSubmit,
            onMove: onMove,
            onDelete: onDelete,
            onEscape: onEscape
        )
        self.searchField = ModelTextField.makeConfigured(model: model)
        self.searchField.delegate = fieldDelegate

        let glassConfig = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        let glassImage = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(glassConfig)
        self.searchIconView = NSImageView(image: glassImage ?? NSImage())
        self.searchIconView.contentTintColor = .secondaryLabelColor
        self.searchIconView.imageAlignment = .alignCenter
        self.searchIconView.imageScaling = .scaleNone

        let chevronConfig = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        let chevronImage = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")?
            .withSymbolConfiguration(chevronConfig)
        self.backButton = NSButton(image: chevronImage ?? NSImage(), target: nil, action: nil)
        self.backButton.isBordered = false
        self.backButton.imagePosition = .imageOnly
        self.backButton.contentTintColor = .secondaryLabelColor
        self.backButton.alignment = .left
        self.backButton.refusesFirstResponder = true
        self.backButton.setAccessibilityLabel("Back")
        self.backButton.isHidden = true

        super.init(frame: .zero)
        wantsLayer = true
        backButton.target = self
        backButton.action = #selector(leaveScope)
        addSubview(searchIconView)
        addSubview(backButton)
        addSubview(searchField)
        updateScope(isInScope: model.scope != .root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func invalidateIntrinsicContentSize() {}

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutChildren()
    }

    func updateScope(isInScope: Bool) {
        guard isInScope != showingBack else { return }
        showingBack = isInScope
        searchIconView.isHidden = isInScope
        backButton.isHidden = !isInScope
    }

    private func layoutChildren() {
        let fieldH = PanelMetrics.searchFieldHeight
        let fieldY = (bounds.height - fieldH) / 2
        let iconFrame = NSRect(x: PanelMetrics.content, y: fieldY, width: PanelMetrics.iconSize, height: fieldH)
        if searchIconView.frame != iconFrame { searchIconView.frame = iconFrame }
        if backButton.frame != iconFrame { backButton.frame = iconFrame }
        let fieldWidth = max(0, bounds.width - PanelMetrics.text - PanelMetrics.content)
        let fieldFrame = NSRect(x: PanelMetrics.text, y: fieldY, width: fieldWidth, height: fieldH)
        if searchField.frame != fieldFrame { searchField.frame = fieldFrame }
    }

    @objc private func leaveScope() {
        model.leaveScope()
    }
}
