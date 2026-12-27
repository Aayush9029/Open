import AppKit
import CoreText
import OpenKit
import SwiftUI

/// A native search field that writes to the model itself. A SwiftUI `TextField` re-lays out the
/// whole panel on every letter; with this one, typing never enters the SwiftUI graph.
struct SearchField: NSViewRepresentable {
    let model: LauncherModel
    let onSubmit: () -> Void
    let onMove: (Int) -> Bool
    let onDelete: () -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ModelTextField {
        let field = ModelTextField()
        field.attach(model: model)
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 24)
        field.promptText = model.scope.prompt
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.allowsEditingTextAttributes = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: ModelTextField, context: Context) {
        context.coordinator.parent = self
    }

    /// Fixed, so SwiftUI doesn't measure the field through Auto Layout after each edit.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ModelTextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: 29)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField

        init(_ parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? ModelTextField else { return }
            let text = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
            field.updatePlaceholderVisibility(isEmpty: text.isEmpty)
            parent.model.searchText = text
        }

        @MainActor private func moveSideways(_ offset: Int) -> Bool {
            parent.model.moveSelection(by: offset)
            return true
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp): parent.onMove(-1)
            case #selector(NSResponder.moveDown): parent.onMove(1)
            case #selector(NSResponder.moveLeft) where parent.model.scope.columns > 1:
                moveSideways(-1)
            case #selector(NSResponder.moveRight) where parent.model.scope.columns > 1:
                moveSideways(1)
            case #selector(NSResponder.deleteBackward), #selector(NSResponder.deleteForward): parent.onDelete()
            // Option-Return
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): parent.model.forceQuitSelected()
            case #selector(NSResponder.insertNewline):
                {
                    parent.onSubmit()
                    return true
                }()
            default: false
            }
        }
    }
}

final class ModelTextField: NSTextField {
    override class var cellClass: AnyClass? {
        get { SearchFieldCell.self }
        set {}
    }

    private static let placeholderFont = NSFont.systemFont(ofSize: 24)
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()
    private static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    private static let placeholderAttrs: [NSAttributedString.Key: Any] = [
        .font: placeholderFont,
        NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
    ]

    var model: LauncherModel?
    private var modelObserverID: Int?
    nonisolated(unsafe) private var closeObserver: NSObjectProtocol?
    private let placeholderLayer = CALayer()
    private var placeholderCache: [String: (image: CGImage, size: NSSize)] = [:]
    private var cachedAppearance: NSAppearance.Name?
    private var cachedScale: CGFloat = 0

    func attach(model: LauncherModel) {
        if let oldModel = self.model, let id = modelObserverID { oldModel.removeObserver(id) }
        self.model = model
        modelObserverID = model.addObserver { [weak self] in self?.syncFromModel() }
        syncFromModel()
    }

    var promptText = "" {
        didSet {
            guard promptText != oldValue else { return }
            setAccessibilityPlaceholderValue(promptText)
            renderPlaceholder()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(placeholderLayer)
        closeObserver = NotificationCenter.default.addObserver(
            forName: LauncherModel.panelDidCloseNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.placeholderCache.removeAll()
            }
        }
    }

    isolated deinit {
        if let model, let id = modelObserverID { model.removeObserver(id) }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func invalidateIntrinsicContentSize() {}

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        if placeholderLayer.contents != nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let size = placeholderLayer.bounds.size
            placeholderLayer.frame = NSRect(x: 2, y: floor((newSize.height - size.height) / 2), width: size.width, height: size.height)
            CATransaction.commit()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        placeholderCache.removeAll()
        cachedAppearance = nil
        renderPlaceholder()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        guard scale != cachedScale else { return }
        placeholderCache.removeAll()
        renderPlaceholder()
    }

    func updatePlaceholderVisibility(isEmpty: Bool) {
        let hide = !isEmpty
        if placeholderLayer.isHidden != hide {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            placeholderLayer.isHidden = hide
            CATransaction.commit()
        }
    }

    func syncFromModel() {
        if let query = model?.searchText {
            if let editor = currentEditor() as? NSTextView {
                if editor.string != query {
                    editor.string = query
                    let end = NSRange(location: query.utf16.count, length: 0)
                    if editor.selectedRange() != end { editor.setSelectedRange(end) }
                }
            } else if stringValue != query {
                stringValue = query
            }
            updatePlaceholderVisibility(isEmpty: query.isEmpty)
        }
        if let prompt = model?.scope.prompt, promptText != prompt {
            promptText = prompt
        }
    }

    private func renderPlaceholder() {
        guard !promptText.isEmpty else {
            placeholderLayer.contents = nil
            return
        }
        let scale = window?.backingScaleFactor ?? 2
        let appearanceName = effectiveAppearance.name
        if cachedAppearance != appearanceName || cachedScale != scale {
            placeholderCache.removeAll()
            cachedAppearance = appearanceName
            cachedScale = scale
        }
        let entry: (image: CGImage, size: NSSize)
        if let cached = placeholderCache[promptText] {
            entry = cached
        } else {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: promptText, attributes: Self.placeholderAttrs))
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let size = NSSize(width: ceil(width), height: ceil(ascent + descent))
            let pxW = max(1, Int(ceil(size.width * scale)))
            let pxH = max(1, Int(ceil(size.height * scale)))
            var cgColor = NSColor.placeholderTextColor.cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance {
                cgColor = NSColor.placeholderTextColor.cgColor
            }
            guard let ctx = CGContext(
                data: nil, width: pxW, height: pxH, bitsPerComponent: 8,
                bytesPerRow: pxW * 4, space: Self.colorSpace, bitmapInfo: Self.bitmapInfo
            ) else { return }
            ctx.scaleBy(x: scale, y: scale)
            ctx.setFillColor(cgColor)
            ctx.textPosition = CGPoint(x: 0, y: ceil(descent))
            CTLineDraw(line, ctx)
            guard let img = ctx.makeImage() else { return }
            entry = (img, size)
            placeholderCache[promptText] = entry
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholderLayer.contentsScale = scale
        placeholderLayer.contents = entry.image
        placeholderLayer.frame = NSRect(
            x: 2, y: floor((bounds.height - entry.size.height) / 2),
            width: entry.size.width, height: entry.size.height
        )
        CATransaction.commit()
    }
}

/// Locks Writing Tools off so AppKit cannot re-enable it when setting up field editor attributes.
private final class SearchFieldEditor: NSTextView {
    override var writingToolsBehavior: NSWritingToolsBehavior {
        get { .none }
        set {}
    }

    override var allowedWritingToolsResultOptions: NSWritingToolsResultOptions {
        get { [] }
        set {}
    }

    override func makeTouchBar() -> NSTouchBar? { nil }
}

/// Supplies a single-line field editor without Writing Tools, spell checking, or TextKit 2
/// viewport subview churn, while keeping full IME and undo support.
private final class SearchFieldCell: NSTextFieldCell {
    private lazy var editor: NSTextView = {
        let view = SearchFieldEditor()
        view.isFieldEditor = true
        view.isRichText = false
        view.allowsUndo = true
        view.usesFontPanel = false
        view.usesRuler = false
        view.usesFindBar = false
        view.usesFindPanel = false
        view.usesInspectorBar = false
        view.allowsCharacterPickerTouchBarItem = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.usesAdaptiveColorMappingForDarkAppearance = false
        // Accessing layoutManager opts into TextKit 1, avoiding per-keystroke viewport subviews.
        _ = view.layoutManager
        return view
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor
    }
}
