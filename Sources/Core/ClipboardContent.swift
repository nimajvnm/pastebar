import AppKit
import CryptoKit
import Foundation

/// One concrete encoding of a clipboard payload, exactly as it sat on the
/// pasteboard. We keep every representation we understand so that a later
/// paste can hand the receiving app the richest form it accepts.
struct Representation: Hashable {
    /// Raw value of an `NSPasteboard.PasteboardType`, or one of our own
    /// storage-only types below.
    let type: String
    let data: Data

    var pasteboardType: NSPasteboard.PasteboardType { .init(type) }

    /// Storage-only type. A file copy puts one `NSPasteboardItem` per file on
    /// the pasteboard; collapsing them into a single newline-separated blob
    /// keeps `ClipboardContent` flat. `ClipboardWriter` expands it again.
    static let fileURLList = "com.pastebar.file-url-list"
}

enum ClipboardKind: String, Hashable, Codable {
    case text
    case richText
    case image
    case files
}

/// The full payload of one clipboard entry. Built at capture time, and
/// rehydrated from the store when we need the bytes back.
struct ClipboardContent: Hashable {
    let kind: ClipboardKind
    /// Ordered richest-first. `representations[0]` is what we consider primary.
    let representations: [Representation]
    /// Single-line, already-truncated string for list rows.
    let previewText: String
    /// Longer excerpt, indexed for full-text search. Empty for non-text kinds.
    let fullText: String
    let byteCount: Int
    /// Small PNG for list rows, generated once at capture. Rows must never
    /// touch the blob store to draw themselves.
    let thumbnail: Data?
    /// SHA-256 hex over the *canonical* payload — see `fingerprint(kind:from:)`.
    let fingerprint: String

    /// Capture-time init: derives the fingerprint from the payload.
    init(kind: ClipboardKind,
         representations: [Representation],
         previewText: String,
         fullText: String = "",
         thumbnail: Data? = nil,
         canonicalPayload: Data) {
        self.init(kind: kind,
                  representations: representations,
                  previewText: previewText,
                  fullText: fullText,
                  thumbnail: thumbnail,
                  fingerprint: Self.fingerprint(kind: kind, from: canonicalPayload))
    }

    /// Rehydration init: the fingerprint is already known from the database, and
    /// the canonical payload may not even be one of the stored representations.
    init(kind: ClipboardKind,
         representations: [Representation],
         previewText: String,
         fullText: String,
         thumbnail: Data?,
         fingerprint: String) {
        self.kind = kind
        self.representations = representations
        self.previewText = previewText
        self.fullText = fullText
        self.byteCount = representations.reduce(0) { $0 + $1.data.count }
        self.thumbnail = thumbnail
        self.fingerprint = fingerprint
    }

    /// Dedupe key.
    ///
    /// The canonical payload is deliberately *not* the primary representation:
    /// for text we hash the plain-text bytes, so the same sentence copied from
    /// TextEdit and from Safari collapses into one entry instead of two that
    /// differ only in their RTF wrapper. Images hash their pixel data and file
    /// copies hash the URL list.
    static func fingerprint(kind: ClipboardKind, from payload: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(kind.rawValue.utf8))
        hasher.update(data: payload)
        return hasher.finalize().hexString
    }
}

extension ClipboardContent {
    /// The unformatted text of this entry, or nil if it has none.
    ///
    /// Read from the pasteboard's own string representation rather than
    /// `fullText`: that column is a truncated search excerpt, and pasting it
    /// would silently hand back a clipped copy of what the user copied.
    var plainText: String? {
        if let utf8 = representations.first(where: {
            $0.type == NSPasteboard.PasteboardType.string.rawValue
        }), let text = String(data: utf8.data, encoding: .utf8) {
            return text
        }
        // Some mail clients put RTF on the pasteboard and nothing else.
        if let rtf = representations.first(where: {
            $0.type == NSPasteboard.PasteboardType.rtf.rawValue
        }), let attributed = NSAttributedString(rtf: rtf.data,
                                                documentAttributes: nil) {
            return attributed.string
        }
        return nil
    }
}

extension Sequence where Element == UInt8 {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
