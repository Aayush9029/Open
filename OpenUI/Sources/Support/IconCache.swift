import AppKit
import OpenKit

/// Keeps small bitmaps per app. The workspace icon carries every representation up to 1024 px
/// and picks one on each draw, which is wasted work for a list row.
@MainActor
public final class IconCache {
    public static let shared = IconCache()
    private struct Key: Hashable {
        let url: URL
        let points: Int
    }

    private var cache: [Key: CGImage] = [:]

    /// Rendered at exactly 2x so drawing at `points` copies pixels instead of resampling.
    func icon(for url: URL, points: Int) -> CGImage? {
        // Thousands of emoji would fill the cache, and one is quick to draw.
        if url.scheme == "emoji" { return Self.render(url, points: points) }
        let key = Key(url: url, points: points)
        if let cached = cache[key] { return cached }
        let image = autoreleasepool { Self.render(url, points: points) }
        cache[key] = image
        return image
    }

    /// Fills the cache one icon at a time, yielding between icons so input stays responsive.
    public func prewarm(_ apps: [AppEntry]) async {
        for app in apps {
            guard !Task.isCancelled else { return }
            _ = icon(for: app.iconURL, points: 22)
            await Task.yield()
        }
        // Decoding full-size icons leaves megabytes of freed heap pages that count as our memory.
        malloc_zone_pressure_relief(nil, 0)
    }

    private static func render(_ url: URL, points: Int) -> CGImage? {
        let pixels = points * 2
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let bounds = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        if url.scheme == "symbol" {
            drawSymbol(url.absoluteString.replacing("symbol:", with: ""), in: bounds)
        } else if url.scheme == "emoji" {
            drawEmoji(url.absoluteString.replacing("emoji:", with: "").removingPercentEncoding ?? "", in: bounds)
        } else {
            NSWorkspace.shared.icon(forFile: url.path).draw(in: bounds)
        }
        NSGraphicsContext.restoreGraphicsState()

        return bitmap.cgImage
    }

    /// A white symbol on a gray tile, in the proportions of the System Settings icons.
    private static func drawSymbol(_ name: String, in bounds: NSRect) {
        let tile = bounds.insetBy(dx: bounds.width * 0.09, dy: bounds.height * 0.09)
        NSColor.systemGray.setFill()
        NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.24, yRadius: tile.width * 0.24).fill()
        let configuration = NSImage.SymbolConfiguration(pointSize: bounds.height * 0.46, weight: .medium)
            .applying(.init(paletteColors: [.white]))
        guard let symbol = symbol(name)?
            .withSymbolConfiguration(configuration) else { return }
        symbol.draw(at: NSPoint(x: bounds.midX - symbol.size.width / 2, y: bounds.midY - symbol.size.height / 2),
                    from: .zero, operation: .sourceOver, fraction: 1)
    }

    /// Apple's Screenshot app draws "record window" with a symbol that isn't public.
    private static func symbol(_ name: String) -> NSImage? {
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) { return image }
        let selector = Selector(("imageWithPrivateSystemSymbolName:accessibilityDescription:"))
        if NSImage.responds(to: selector),
           let image = NSImage.perform(selector, with: name, with: nil)?.takeUnretainedValue() as? NSImage { return image }
        return NSImage(systemSymbolName: name.replacing(".badge.record", with: ""), accessibilityDescription: nil)
    }

    private static func drawEmoji(_ emoji: String, in bounds: NSRect) {
        let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: bounds.height * 0.78)])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}
