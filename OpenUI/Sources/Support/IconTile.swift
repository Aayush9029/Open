import AppKit
import SwiftUI

/// The rounded color tile behind the icon of a command: a soft gradient, a white symbol and a thin
/// light edge.
enum IconTile {
    /// Matches the free space around the icons of apps, so that both look equally large.
    private static let margin: CGFloat = 0.06
    private static let cornerRatio: CGFloat = 0.29
    private static let symbolRatio: CGFloat = 0.54
    private static let symbolLimit: CGFloat = 0.68

    /// `name` can end in `#` and a color.
    static func drawSymbol(_ name: String, in bounds: NSRect) {
        let parts = name.split(separator: "#")
        let tile = tileRect(bounds)
        let color = color(parts.count > 1 ? String(parts[1]) : "")
        NSGraphicsContext.saveGraphicsState()
        path(tile).addClip()
        let top = color.blended(withFraction: 0.28, of: .white) ?? color
        let bottom = color.blended(withFraction: 0.08, of: .black) ?? color
        NSGradient(starting: bottom, ending: top)?.draw(in: tile, angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        drawEdge(tile)

        let configuration = NSImage.SymbolConfiguration(pointSize: tile.height * symbolRatio, weight: .bold)
        guard let symbol = symbol(String(parts[0]))?.withSymbolConfiguration(configuration) else { return }
        draw(symbol, tint: .white, limit: tile.width * symbolLimit, in: bounds)
    }

    static func drawAsset(_ name: String, in bounds: NSRect) {
        guard let url = Bundle.module.url(forResource: name, withExtension: "png"), let image = NSImage(contentsOf: url) else { return }
        let tile = tileRect(bounds)
        NSGraphicsContext.saveGraphicsState()
        path(tile).addClip()
        // A little larger than the tile, because the pictures have corners of their own.
        image.draw(in: tile.insetBy(dx: -tile.width * 0.02, dy: -tile.height * 0.02))
        NSGraphicsContext.restoreGraphicsState()
        drawEdge(tile)
    }

    /// macOS tints folders with the accent color, which would hide them on a selected row.
    static func drawFolder(_ icon: NSImage, in bounds: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        icon.draw(in: bounds)
        context.setBlendMode(.color)
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.65, blue: 0.95, alpha: 1))
        context.fill(bounds)
        context.setBlendMode(.normal)
        icon.draw(in: bounds, from: .zero, operation: .destinationIn, fraction: 1)
        context.endTransparencyLayer()
    }

    /// Tints the shape as a whole. A palette would paint every layer and hide the details of filled symbols.
    private static func draw(_ symbol: NSImage, tint: NSColor, limit: CGFloat, in bounds: NSRect) {
        let scale = min(1, limit / max(symbol.size.width, symbol.size.height))
        let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
        let target = NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        symbol.draw(in: target)
        tint.setFill()
        target.insetBy(dx: -1, dy: -1).fill(using: .sourceIn)
        context.endTransparencyLayer()
    }

    private static func tileRect(_ bounds: NSRect) -> NSRect {
        bounds.insetBy(dx: (bounds.width * margin).rounded(), dy: (bounds.height * margin).rounded())
    }

    private static func path(_ rect: NSRect) -> NSBezierPath {
        NSBezierPath(cgPath: RoundedRectangle(cornerRadius: rect.width * cornerRatio, style: .continuous).path(in: rect).cgPath)
    }

    private static func drawEdge(_ tile: NSRect) {
        let width = max(1, tile.width / 32)
        let edge = path(tile.insetBy(dx: width / 2, dy: width / 2))
        edge.lineWidth = width
        NSColor.white.withAlphaComponent(0.3).setStroke()
        edge.stroke()
    }

    private static func color(_ name: String) -> NSColor {
        switch name {
        case "blue": .systemBlue
        case "teal": .systemTeal
        case "cyan": .systemCyan
        case "indigo": .systemIndigo
        case "purple": .systemPurple
        case "pink": .systemPink
        case "red": .systemRed
        case "orange": .systemOrange
        case "yellow": NSColor(srgbRed: 1, green: 0.7, blue: 0, alpha: 1)
        case "green": .systemGreen
        case "brown": .systemBrown
        case "graphite": NSColor(white: 0.25, alpha: 1)
        default: .systemGray
        }
    }

    /// Apple's Screenshot app draws "record window" with a symbol that isn't public.
    private static func symbol(_ name: String) -> NSImage? {
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) { return image }
        let selector = Selector(("imageWithPrivateSystemSymbolName:accessibilityDescription:"))
        if NSImage.responds(to: selector),
           let image = NSImage.perform(selector, with: name, with: nil)?.takeUnretainedValue() as? NSImage { return image }
        return NSImage(systemSymbolName: name.replacing(".badge.record", with: ""), accessibilityDescription: nil)
    }
}
