import AppKit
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
        field.model = model
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 24)
        field.placeholderString = model.scope.prompt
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
            guard let field = notification.object as? NSTextField else { return }
            parent.model.searchText = field.stringValue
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

    var model: LauncherModel?

    override func invalidateIntrinsicContentSize() {}

    /// AppKit re-runs layout when the query changes, which covers resets made by the model.
    override func layout() {
        if let query = model?.searchText {
            if let editor = currentEditor() as? NSTextView {
                let current = editor.string
                if current != query {
                    if !current.isEmpty, !query.isEmpty {
                        editor.string = query
                        editor.setSelectedRange(NSRange(location: query.utf16.count, length: 0))
                    } else {
                        stringValue = query
                    }
                }
            } else if stringValue != query {
                stringValue = query
            }
        }
        if let prompt = model?.scope.prompt, placeholderString != prompt { placeholderString = prompt }
        super.layout()
    }
}

/// Supplies a single-line field editor without Writing Tools, spell checking, or TextKit 2
/// viewport subview churn, while keeping full IME and undo support.
private final class SearchFieldCell: NSTextFieldCell {
    private lazy var editor: NSTextView = {
        let view = NSTextView()
        view.isFieldEditor = true
        view.isRichText = false
        view.allowsUndo = true
        view.usesFontPanel = false
        view.usesRuler = false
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
        view.writingToolsBehavior = .none
        view.usesAdaptiveColorMappingForDarkAppearance = false
        // Accessing layoutManager opts into TextKit 1, avoiding per-keystroke viewport subviews.
        _ = view.layoutManager
        return view
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor
    }
}
