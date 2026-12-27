import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Changes the images selected in Finder, or else the copied ones. Always writes new files.
enum ImageConverter {
    enum Change: Sendable {
        case convert(UTType)
        case scaleHalf, rotate, flipHorizontally, flipVertically, removeMetadata, removeBackground
    }

    static func canWrite(_ type: UTType) -> Bool {
        (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(type.identifier) == true
    }

    @MainActor
    static func run(_ change: Change) async {
        let files = await sourceFiles()
        if files.isEmpty {
            guard let data = NSPasteboard.general.data(forType: .png) ?? NSPasteboard.general.data(forType: .tiff) else {
                return HUD.show("Select images in Finder, or copy one", symbol: "photo.badge.exclamationmark")
            }
            guard let result = await Task.detached(operation: { apply(change, to: data, fallback: .png) }).value else {
                return HUD.show("Couldn’t change the image", symbol: "exclamationmark.triangle.fill")
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(result.data, forType: .init(result.type.identifier))
            return HUD.show("Copied as \(name(of: result.type))", symbol: "checkmark")
        }
        let written = await Task.detached { files.compactMap { write(change, file: $0) } }.value
        guard !written.isEmpty else { return HUD.show("Couldn’t change the images", symbol: "exclamationmark.triangle.fill") }
        NSWorkspace.shared.activateFileViewerSelecting(written)
        HUD.show("Saved \(written.count) of \(files.count) \(files.count == 1 ? "image" : "images")", symbol: "checkmark")
    }

    private static func name(of type: UTType) -> String { type.preferredFilenameExtension?.uppercased() ?? "image" }

    // MARK: Source

    @MainActor
    private static func sourceFiles() async -> [URL] {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" {
            let selected = await finderSelection()
            if !selected.isEmpty { return selected }
        }
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let copied = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        return copied.filter(isImage)
    }

    private static func finderSelection() async -> [URL] {
        let script = """
        tell application "Finder" to set chosen to selection as alias list
        set output to ""
        repeat with one in chosen
            set output to output & POSIX path of one & linefeed
        end repeat
        return output
        """
        let output = await Subprocess.output("/usr/bin/osascript", ["-e", script]) ?? ""
        return output.split(separator: "\n").map { URL(filePath: String($0)) }.filter(isImage)
    }

    private static func isImage(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    // MARK: Changes

    static func write(_ change: Change, file: URL) -> URL? {
        guard let data = try? Data(contentsOf: file),
              let result = apply(change, to: data, fallback: .png) else { return nil }
        let folder = file.deletingLastPathComponent()
        let base = file.deletingPathExtension().lastPathComponent + suffix(change)
        let ending = result.type.preferredFilenameExtension ?? "png"
        for attempt in 1...999 {
            let target = folder.appending(path: attempt == 1 ? "\(base).\(ending)" : "\(base) \(attempt).\(ending)")
            do {
                try result.data.write(to: target, options: .withoutOverwriting)
                return target
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                return nil
            }
        }
        return nil
    }

    private static func suffix(_ change: Change) -> String {
        switch change {
        case .convert: ""
        case .scaleHalf: " 50%"
        case .rotate: " rotated"
        case .flipHorizontally, .flipVertically: " flipped"
        case .removeMetadata: " clean"
        case .removeBackground: " cutout"
        }
    }

    static func apply(_ change: Change, to data: Data, fallback: UTType) -> (data: Data, type: UTType)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), var image = uprightImage(source) else { return nil }
        let original = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
        var type = original.flatMap { canWrite($0) ? $0 : nil } ?? fallback
        switch change {
        case let .convert(target): type = target
        case .scaleHalf: image = draw(image, width: max(1, image.width / 2), height: max(1, image.height / 2)) ?? image
        case .rotate: image = oriented(image, .right) ?? image
        case .flipHorizontally: image = oriented(image, .upMirrored) ?? image
        case .flipVertically: image = oriented(image, .downMirrored) ?? image
        case .removeMetadata: break
        case .removeBackground:
            guard let cutout = cutout(image) else { return nil }
            image = cutout
            type = .png
        }
        // JPEG has no transparency, and would turn clear pixels black.
        if type == .jpeg { image = draw(image, width: image.width, height: image.height, background: .white) ?? image }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? (output as Data, type) : nil
    }

    /// Photos store their rotation as metadata, which the new file doesn't keep.
    private static func uprightImage(_ source: CGImageSource) -> CGImage? {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let raw = properties?[kCGImagePropertyOrientation] as? UInt32, raw != 1,
              let orientation = CGImagePropertyOrientation(rawValue: raw) else { return image }
        return oriented(image, orientation)
    }

    private static func oriented(_ image: CGImage, _ orientation: CGImagePropertyOrientation) -> CGImage? {
        render(CIImage(cgImage: image).oriented(orientation), like: image)
    }

    private static func render(_ result: CIImage, like image: CGImage) -> CGImage? {
        CIContext().createCGImage(result, from: result.extent, format: .RGBA8, colorSpace: rgbSpace(image))
    }

    private static func rgbSpace(_ image: CGImage) -> CGColorSpace {
        guard let space = image.colorSpace, space.model == .rgb else { return CGColorSpace(name: CGColorSpace.sRGB)! }
        return space
    }

    private static func draw(_ image: CGImage, width: Int, height: Int, background: CGColor? = nil) -> CGImage? {
        let alpha: CGImageAlphaInfo = background == nil ? .premultipliedLast : .noneSkipLast
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: rgbSpace(image), bitmapInfo: alpha.rawValue
        ) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if let background {
            context.setFillColor(background)
            context.fill(bounds)
        }
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        return context.makeImage()
    }

    private static func cutout(_ image: CGImage) -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let result = request.results?.first,
              let buffer = try? result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        else { return nil }
        return render(CIImage(cvPixelBuffer: buffer), like: image)
    }
}
