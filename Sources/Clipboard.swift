import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Clipboard {
    private static let dataTypes: [NSPasteboard.PasteboardType] =
        [.png, .tiff, .init("public.jpeg"), .init("public.heic")]

    /// Looks at the declared types only, which never triggers a privacy prompt.
    static func hasImage(_ pasteboard: NSPasteboard) -> Bool {
        let types = pasteboard.types ?? []
        return types.contains(.fileURL) || dataTypes.contains(where: types.contains)
    }

    /// Whether reading without the user pressing ⌘V is acceptable.
    /// `.default` may show the system prompt once; after a refusal or a one-time answer
    /// the system reports `.ask` or `.alwaysDeny`, and we stop asking.
    static func mayReadUnprompted(_ pasteboard: NSPasteboard) -> Bool {
        if #available(macOS 15.4, *) {
            switch pasteboard.accessBehavior {
            case .ask, .alwaysDeny: return false
            default: return true
            }
        }
        return true
    }

    static func read(_ pasteboard: NSPasteboard) -> BaseImage? {
        // A file copied in Finder also carries its icon as TIFF, so the file comes first.
        if pasteboard.types?.contains(.fileURL) == true {
            let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
            guard let url = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.first,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return decode(source)
        }
        for type in dataTypes {
            if let data = pasteboard.data(forType: type),
               let source = CGImageSourceCreateWithData(data as CFData, nil),
               let image = decode(source) {
                return image
            }
        }
        return nil
    }

    static func decode(_ source: CGImageSource) -> BaseImage? {
        guard CGImageSourceGetCount(source) > 0,
              var image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        // Photos may be stored rotated.
        if let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, orientation != 1 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(image.width, image.height),
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) ?? image
        }
        return BaseImage(cg: image, dpi: dpi)
    }

    static func encode(_ image: CGImage, dpi: CGFloat, as type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { return nil }
        let properties: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    @discardableResult
    static func write(_ image: CGImage, dpi: CGFloat, to pasteboard: NSPasteboard) -> Bool {
        guard let png = encode(image, dpi: dpi, as: .png),
              let tiff = encode(image, dpi: dpi, as: .tiff) else { return false }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setData(tiff, forType: .tiff)
        return pasteboard.writeObjects([item])
    }
}
