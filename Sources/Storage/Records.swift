import Foundation
import GRDB

/// Database row for `clipboardItem`. Kept separate from `ClipboardItem` so the
/// domain model stays free of persistence concerns and column renames don't
/// ripple into the UI.
struct ItemRecord: Codable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "clipboardItem"

    var id: Int64?
    var fingerprint: String
    var kind: String
    var previewText: String
    var fullText: String
    var byteCount: Int
    var sourceBundleIdentifier: String?
    var sourceName: String?
    var firstCopiedAt: Date
    var lastCopiedAt: Date
    var copyCount: Int
    var isPinned: Bool
    var thumbnail: Data?

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

extension ItemRecord {
    init(content: ClipboardContent, source: SourceApp?, now: Date = Date()) {
        self.id = nil
        self.fingerprint = content.fingerprint
        self.kind = content.kind.rawValue
        self.previewText = content.previewText
        self.fullText = content.fullText
        self.byteCount = content.byteCount
        self.sourceBundleIdentifier = source?.bundleIdentifier
        self.sourceName = source?.localizedName
        self.firstCopiedAt = now
        self.lastCopiedAt = now
        self.copyCount = 1
        self.isPinned = false
        self.thumbnail = content.thumbnail
    }

    /// Returns nil for rows we can no longer interpret — an unknown `kind`
    /// after a downgrade, say. Skipping beats crashing on someone's history.
    func toItem() -> ClipboardItem? {
        guard let id, let parsedKind = ClipboardKind(rawValue: kind) else { return nil }
        var source: SourceApp?
        if let bundleIdentifier = sourceBundleIdentifier {
            source = SourceApp(bundleIdentifier: bundleIdentifier,
                               localizedName: sourceName ?? bundleIdentifier)
        }
        return ClipboardItem(id: id,
                             fingerprint: fingerprint,
                             kind: parsedKind,
                             previewText: previewText,
                             source: source,
                             firstCopiedAt: firstCopiedAt,
                             lastCopiedAt: lastCopiedAt,
                             copyCount: copyCount,
                             isPinned: isPinned,
                             byteCount: byteCount,
                             thumbnail: thumbnail,
                             hasIndexedText: !fullText.isEmpty)
    }
}

/// One stored encoding of an item's payload. Exactly one of `inlineData` and
/// `blobHash` is non-nil — see `BlobStore.inlineLimit`.
struct RepresentationRecord: Codable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "representation"

    var id: Int64?
    var itemId: Int64
    var ordinal: Int
    var type: String
    var byteCount: Int
    var inlineData: Data?
    var blobHash: String?

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
