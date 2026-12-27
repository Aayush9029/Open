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
        let source = NSWorkspace.shared.icon(forFile: url.path)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()

        return bitmap.cgImage
    }
}
