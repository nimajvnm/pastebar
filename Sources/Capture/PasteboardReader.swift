import AppKit
import Foundation
import ImageIO

/// Turns the raw contents of an `NSPasteboard` into a `ClipboardContent`.
@MainActor
enum PasteboardReader {
    /// Skip anything larger than this. Reading a huge representation can force
    /// a lazy `NSPasteboardItemDataProvider` to materialise data on the owning
    /// app's main thread, which is a good way to make other apps stutter.
    static let maxRepresentationBytes = 16 * 1024 * 1024

    static func read(_ pasteboard: NSPasteboard,
                     source: SourceApp?,
                     excluding excluded: Set<String>) -> ClipboardContent? {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return nil }
        guard !PrivacyFilter.shouldIgnore(items: items, source: source, excluding: excluded)
        else { return nil }

        // Richest kind wins. Order matters: a file copy from Finder also
        // carries a string representation, and an image copy often carries
        // several encodings.
        return readFiles(items) ?? readImage(items) ?? readText(items)
    }

    // MARK: - Files

    private static func readFiles(_ items: [NSPasteboardItem]) -> ClipboardContent? {
        let urls = items.compactMap { item -> URL? in
            guard let string = item.string(forType: .fileURL) else { return nil }
            return URL(string: string)
        }
        guard !urls.isEmpty else { return nil }

        let joined = urls.map(\.absoluteString).joined(separator: "\n")
        let payload = Data(joined.utf8)
        let names = urls.map { $0.lastPathComponent }

        let preview: String
        if names.count == 1 {
            preview = names[0]
        } else {
            preview = "\(names.count) items — " + names.prefix(3).joined(separator: ", ")
        }

        return ClipboardContent(
            kind: .files,
            representations: [Representation(type: Representation.fileURLList, data: payload)],
            previewText: preview,
            fullText: urls.map(\.path).joined(separator: "\n"),
            canonicalPayload: payload
        )
    }

    // MARK: - Images

    /// Preferred image encodings, best first. PNG before TIFF because it is
    /// dramatically smaller for the screenshots people actually copy.
    private static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init("public.jpeg"),
    ]

    private static func readImage(_ items: [NSPasteboardItem]) -> ClipboardContent? {
        guard let item = items.first else { return nil }

        var representations: [Representation] = []
        for type in imageTypes {
            guard item.types.contains(type),
                  let data = item.data(forType: type),
                  !data.isEmpty,
                  data.count <= maxRepresentationBytes
            else { continue }
            representations.append(Representation(type: type.rawValue, data: data))
        }
        guard let primary = representations.first else { return nil }

        let dimensions = pixelSize(of: primary.data)
        let preview: String
        if let dimensions {
            preview = "Image \(dimensions.width) × \(dimensions.height)"
        } else {
            preview = "Image"
        }

        return ClipboardContent(
            kind: .image,
            representations: representations,
            previewText: preview,
            thumbnail: thumbnail(from: primary.data),
            canonicalPayload: primary.data
        )
    }

    /// Downsamples through ImageIO, which reads only as much of the file as the
    /// thumbnail needs. Decoding a 6000px screenshot to produce a 64px icon on
    /// every copy would be a noticeable cost on the capture path.
    private static func thumbnail(from data: Data, maxPixelSize: Int = 64) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary
        ) else { return nil }

        return NSBitmapImageRep(cgImage: image)
            .representation(using: .png, properties: [:])
    }

    /// Reads dimensions from image metadata without decoding the pixels.
    private static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }

    // MARK: - Text

    private static func readText(_ items: [NSPasteboardItem]) -> ClipboardContent? {
        guard let item = items.first else { return nil }

        var representations: [Representation] = []
        for type in [NSPasteboard.PasteboardType.rtf, .html, .string] {
            guard item.types.contains(type),
                  let data = item.data(forType: type),
                  !data.isEmpty,
                  data.count <= maxRepresentationBytes
            else { continue }
            representations.append(Representation(type: type.rawValue, data: data))
        }
        guard !representations.isEmpty else { return nil }

        let plain = item.string(forType: .string) ?? plainText(fromRTF: item) ?? ""
        guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let isRich = representations.contains {
            $0.type == NSPasteboard.PasteboardType.rtf.rawValue
                || $0.type == NSPasteboard.PasteboardType.html.rawValue
        }

        return ClipboardContent(
            kind: isRich ? .richText : .text,
            representations: representations,
            previewText: singleLinePreview(plain),
            fullText: String(plain.prefix(8_192)),
            // Hash the plain text, not the RTF — see ClipboardContent.fingerprint.
            canonicalPayload: Data(plain.utf8)
        )
    }

    private static func plainText(fromRTF item: NSPasteboardItem) -> String? {
        guard let data = item.data(forType: .rtf),
              let attributed = NSAttributedString(rtf: data, documentAttributes: nil)
        else { return nil }
        return attributed.string
    }

    /// Collapse whitespace so multi-line snippets render as one tidy row.
    private static func singleLinePreview(_ text: String, limit: Int = 140) -> String {
        let collapsed = text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return collapsed.count > limit
            ? String(collapsed.prefix(limit)) + "…"
            : collapsed
    }
}
