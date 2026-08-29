import Foundation
import GRDB

/// Everything that touches the database. Deliberately not main-actor bound:
/// `ValueObservation` calls `fetchItems` on a database queue.
final class ClipboardStore: Sendable {
    let database: DatabaseQueue
    private let blobs: BlobStore
    /// A closure, not a value: retention limits live in preferences and must
    /// take effect without relaunching. Reading them off the main actor is why
    /// this goes through `UserDefaults` rather than `Preferences`.
    private let policy: @Sendable () -> RetentionPolicy

    init(database: DatabaseQueue,
         blobs: BlobStore,
         policy: @escaping @Sendable () -> RetentionPolicy) {
        self.database = database
        self.blobs = blobs
        self.policy = policy
    }

    // MARK: - Reading

    /// The list query. Pinned entries float to the top; everything else is
    /// most-recently-copied first.
    ///
    /// An empty `query` skips FTS entirely rather than matching everything,
    /// because a MATCH against every row is far slower than a plain index scan.
    func fetchItems(_ db: Database,
                    query: String,
                    kinds: [ClipboardKind]? = nil,
                    sourceBundleIdentifier: String? = nil,
                    limit: Int) throws -> [ClipboardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Built as fragments so the filters compose with either branch below
        // rather than each branch growing its own combinations.
        var conditions: [String] = []
        var filterArguments: [any DatabaseValueConvertible] = []
        if let kinds, !kinds.isEmpty {
            let placeholders = Array(repeating: "?", count: kinds.count)
                .joined(separator: ", ")
            conditions.append("item.kind IN (\(placeholders))")
            filterArguments.append(contentsOf: kinds.map(\.rawValue))
        }
        if let sourceBundleIdentifier {
            conditions.append("item.sourceBundleIdentifier = ?")
            filterArguments.append(sourceBundleIdentifier)
        }

        let records: [ItemRecord]
        if trimmed.isEmpty {
            let whereClause = conditions.isEmpty
                ? ""
                : "WHERE " + conditions.joined(separator: " AND ")
            records = try ItemRecord.fetchAll(db, sql: """
                SELECT item.* FROM clipboardItem item
                \(whereClause)
                 ORDER BY item.isPinned DESC, item.lastCopiedAt DESC
                 LIMIT ?
                """, arguments: StatementArguments(filterArguments + [limit]))
        } else if let pattern = FTS5Pattern(matchingAllPrefixesIn: trimmed) {
            // Prefix matching on every token: typing "inv" finds "invoice"
            // before the word is finished, which is what search-as-you-type has
            // to do to feel instant.
            let andClause = conditions.isEmpty
                ? ""
                : "AND " + conditions.joined(separator: " AND ")
            let arguments: [any DatabaseValueConvertible] =
                [pattern] + filterArguments + [limit]
            records = try ItemRecord.fetchAll(db, sql: """
                SELECT item.* FROM clipboardItem item
                  JOIN clipboardItemSearch search ON search.rowid = item.id
                 WHERE clipboardItemSearch MATCH ? \(andClause)
                 ORDER BY item.isPinned DESC, item.lastCopiedAt DESC
                 LIMIT ?
                """, arguments: StatementArguments(arguments))
        } else {
            // The query was all punctuation and produced no tokens.
            records = []
        }

        return records.compactMap { $0.toItem() }
    }

    /// The apps that actually appear in history, for the source filter. Reading
    /// the column beats asking the system for running apps: an entry copied
    /// from something since quit still deserves to be filterable.
    func sources(_ db: Database) throws -> [SourceApp] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT DISTINCT sourceBundleIdentifier AS bundleIdentifier,
                   sourceName AS name
              FROM clipboardItem
             WHERE sourceBundleIdentifier IS NOT NULL
             ORDER BY sourceName COLLATE NOCASE
            """)
        return rows.compactMap { row in
            guard let bundleIdentifier: String = row["bundleIdentifier"]
            else { return nil }
            let name: String? = row["name"]
            return SourceApp(bundleIdentifier: bundleIdentifier,
                             localizedName: name ?? bundleIdentifier)
        }
    }

    /// Text recognised from an image, written back after the entry was already
    /// saved. The FTS5 update trigger reindexes the row, so the screenshot
    /// becomes searchable the moment this lands.
    func setFullText(_ text: String, itemID: Int64) throws {
        try database.write { db in
            try db.execute(
                sql: "UPDATE clipboardItem SET fullText = ? WHERE id = ?",
                arguments: [text, itemID])
        }
    }

    func fullText(for itemID: Int64) throws -> String? {
        try database.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT fullText FROM clipboardItem WHERE id = ?",
                arguments: [itemID])
        }
    }

    /// Loads the payload bytes for one entry. Called at paste time, not at
    /// list time.
    func content(for itemID: Int64) throws -> ClipboardContent? {
        try database.read { db in
            guard let record = try ItemRecord.fetchOne(db, key: itemID),
                  let kind = ClipboardKind(rawValue: record.kind)
            else { return nil }

            let rows = try RepresentationRecord.fetchAll(db, sql: """
                SELECT * FROM representation WHERE itemId = ? ORDER BY ordinal
                """, arguments: [itemID])

            let representations = try rows.compactMap { row -> Representation? in
                if let data = row.inlineData {
                    return Representation(type: row.type, data: data)
                }
                guard let hash = row.blobHash else { return nil }
                return Representation(type: row.type, data: try blobs.load(hash: hash))
            }
            guard !representations.isEmpty else { return nil }

            return ClipboardContent(kind: kind,
                                    representations: representations,
                                    previewText: record.previewText,
                                    fullText: record.fullText,
                                    thumbnail: record.thumbnail,
                                    fingerprint: record.fingerprint)
        }
    }

    // MARK: - Writing

    /// Records a copy, collapsing it into the existing row when the fingerprint
    /// already exists.
    @discardableResult
    func record(content: ClipboardContent, source: SourceApp?) throws -> Int64 {
        try database.write { db in
            if let existing = try ItemRecord
                .filter(Column("fingerprint") == content.fingerprint)
                .fetchOne(db),
               let id = existing.id {
                // COALESCE so a copy we could not attribute does not erase the
                // source app we learned the first time round.
                try db.execute(sql: """
                    UPDATE clipboardItem
                       SET lastCopiedAt = ?,
                           copyCount = copyCount + 1,
                           sourceBundleIdentifier = COALESCE(?, sourceBundleIdentifier),
                           sourceName = COALESCE(?, sourceName)
                     WHERE id = ?
                    """,
                    arguments: [Date(),
                                source?.bundleIdentifier,
                                source?.localizedName,
                                id])
                return id
            }

            var record = ItemRecord(content: content, source: source)
            try record.insert(db)
            guard let id = record.id else { return 0 }

            for (ordinal, representation) in content.representations.enumerated() {
                var row = RepresentationRecord(id: nil,
                                               itemId: id,
                                               ordinal: ordinal,
                                               type: representation.type,
                                               byteCount: representation.data.count,
                                               inlineData: nil,
                                               blobHash: nil)
                if representation.data.count <= BlobStore.inlineLimit {
                    row.inlineData = representation.data
                } else {
                    row.blobHash = try blobs.store(representation.data)
                }
                try row.insert(db)
            }

            // Cheap, indexed, and keeps the table from growing without bound
            // between full prunes.
            try pruneByCount(db)
            return id
        }
    }

    func setPinned(_ isPinned: Bool, itemID: Int64) throws {
        try database.write { db in
            try db.execute(sql: "UPDATE clipboardItem SET isPinned = ? WHERE id = ?",
                           arguments: [isPinned, itemID])
        }
    }

    func delete(itemID: Int64) throws {
        try database.write { db in
            _ = try ItemRecord.deleteOne(db, key: itemID)
        }
    }

    /// Clears unpinned history. Pins survive: losing them to a stray click on
    /// Clear would be the kind of data loss users do not forgive.
    func deleteUnpinned() throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM clipboardItem WHERE isPinned = 0")
        }
    }

    #if DEBUG
    /// Bulk insert for development. One transaction, no retention pass, and
    /// everything inline — this exists to make the table big, not realistic.
    func seed(_ contents: [ClipboardContent]) throws {
        try database.write { db in
            for content in contents {
                var record = ItemRecord(content: content, source: nil)
                try record.insert(db)
                guard let id = record.id else { continue }
                for (ordinal, representation) in content.representations.enumerated() {
                    var row = RepresentationRecord(id: nil,
                                                   itemId: id,
                                                   ordinal: ordinal,
                                                   type: representation.type,
                                                   byteCount: representation.data.count,
                                                   inlineData: representation.data,
                                                   blobHash: nil)
                    try row.insert(db)
                }
            }
        }
    }
    #endif

    // MARK: - Retention

    /// Count cap only. Runs inside the insert transaction.
    private func pruneByCount(_ db: Database) throws {
        let limit = policy().maxItems
        guard limit != .max else { return }
        try db.execute(sql: """
            DELETE FROM clipboardItem
             WHERE isPinned = 0
               AND id NOT IN (
                   SELECT id FROM clipboardItem
                    WHERE isPinned = 0
                    ORDER BY lastCopiedAt DESC
                    LIMIT ?
               )
            """, arguments: [limit])
    }

    /// Age and byte caps plus orphaned-blob collection. Runs at launch and on a
    /// slow timer: it walks the whole table and the blob directory, so it does
    /// not belong on the copy path.
    func pruneFully() throws {
        let liveHashes: Set<String> = try database.write { db in
            let maxAge = self.policy().maxAge
            if maxAge != .greatestFiniteMagnitude {
                let cutoff = Date().addingTimeInterval(-maxAge)
                try db.execute(sql: """
                    DELETE FROM clipboardItem WHERE isPinned = 0 AND lastCopiedAt < ?
                    """, arguments: [cutoff])
            }

            try pruneByCount(db)
            try pruneByBytes(db)

            let hashes = try String.fetchAll(db, sql: """
                SELECT DISTINCT blobHash FROM representation WHERE blobHash IS NOT NULL
                """)
            return Set(hashes)
        }

        _ = try blobs.removeOrphans(keeping: liveHashes)
    }

    /// Walks newest-first and drops everything past the byte budget.
    ///
    /// Pinned bytes are charged against the budget but never freed: the cap is
    /// about disk footprint, and a pin is an explicit instruction to keep.
    private func pruneByBytes(_ db: Database) throws {
        let allowance = policy().maxTotalBytes
        guard allowance != .max else { return }

        let pinnedBytes = try Int.fetchOne(db, sql: """
            SELECT COALESCE(SUM(byteCount), 0) FROM clipboardItem WHERE isPinned = 1
            """) ?? 0

        var budget = allowance - pinnedBytes
        var doomed: [Int64] = []

        let rows = try Row.fetchAll(db, sql: """
            SELECT id, byteCount FROM clipboardItem
             WHERE isPinned = 0
             ORDER BY lastCopiedAt DESC
            """)

        for row in rows {
            let id: Int64 = row["id"]
            let bytes: Int = row["byteCount"]
            if budget < bytes {
                doomed.append(id)   // and so is everything older
            } else {
                budget -= bytes
            }
        }

        guard !doomed.isEmpty else { return }
        let list = doomed.map(String.init).joined(separator: ",")
        try db.execute(sql: "DELETE FROM clipboardItem WHERE id IN (\(list))")
    }
}
