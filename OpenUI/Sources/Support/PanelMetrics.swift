import Foundation

/// The spacing of the launcher panel. Search icon, labels, row icons and emoji share one left edge.
enum PanelMetrics {
    static let size = CGSize(width: 760, height: 480)
    /// From the panel edge to highlights, emoji tiles and buttons.
    static let edge: CGFloat = 8
    /// From a highlight to its content, and from an icon to its text.
    static let padding: CGFloat = 12
    static let iconSize: CGFloat = 24
    static let content = edge + padding
    static let text = content + iconSize + padding
    static let highlightRadius: CGFloat = 10

    static let searchFieldHeight: CGFloat = 29
    static let searchHeaderHeight = searchFieldHeight + 2 * 18
    static let actionBarWidth: CGFloat = 320
    static let rowSpacing: CGFloat = 2
    static let rowHeight: CGFloat = 38
    static let headerHeight: CGFloat = 32
    static let eventHeight = rowHeight + rowSpacing
    static let eventMargin: CGFloat = 5
    static let buttonHeight: CGFloat = 36
    /// With this height the list ends on a whole row, with and without the next event.
    static let footerHeight = buttonHeight + edge * 2

    static let gridRowHeight: CGFloat = 63
    static let gridSpacing: CGFloat = 6
}
