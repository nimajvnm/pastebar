import Foundation
import GRDB

enum AppDatabase {
    /// `~/Library/Application Support/PasteBar`
    static func supportDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
                                               in: .userDomainMask,
                                               appropriateFor: nil,
                                               create: true)
        let root = base.appendingPathComponent("PasteBar", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func makeStore(
        policy: @escaping @Sendable () -> RetentionPolicy = { .fromDefaults() }
    ) throws -> ClipboardStore {
        let root = try supportDirectory()

        var configuration = Configuration()
        configuration.foreignKeysEnabled = true

        // A DatabaseQueue rather than a DatabasePool: writes here are single
        // small inserts a few times a second at worst, and serialising them
        // removes a whole category of concurrency questions.
        let database = try DatabaseQueue(
            path: root.appendingPathComponent("history.sqlite").path,
            configuration: configuration
        )
        try migrator.migrate(database)

        let blobs = try BlobStore(directory: root.appendingPathComponent("Blobs",
                                                                        isDirectory: true))
        return ClipboardStore(database: database, blobs: blobs, policy: policy)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        #if DEBUG
        // Convenience while the schema is still moving. Remove before shipping
        // anything a user would be upset to lose.
        migrator.eraseDatabaseOnSchemaChange = true
        #endif

        migrator.registerMigration("v1.schema") { db in
            try db.create(table: "clipboardItem") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("fingerprint", .text).notNull().unique()
                t.column("kind", .text).notNull()
                t.column("previewText", .text).notNull()
                t.column("fullText", .text).notNull().defaults(to: "")
                t.column("byteCount", .integer).notNull()
                t.column("sourceBundleIdentifier", .text)
                t.column("sourceName", .text)
                t.column("firstCopiedAt", .datetime).notNull()
                t.column("lastCopiedAt", .datetime).notNull()
                t.column("copyCount", .integer).notNull().defaults(to: 1)
                t.column("isPinned", .boolean).notNull().defaults(to: false)
            }

            // Raw SQL because the sort order matters: this index is what makes
            // the default "pinned first, then newest" query a straight scan.
            try db.execute(sql: """
                CREATE INDEX idx_item_recency
                    ON clipboardItem(isPinned DESC, lastCopiedAt DESC)
                """)

            try db.create(table: "representation") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("itemId", .integer)
                    .notNull()
                    .indexed()
                    .references("clipboardItem", onDelete: .cascade)
                t.column("ordinal", .integer).notNull()
                t.column("type", .text).notNull()
                t.column("byteCount", .integer).notNull()
                t.column("inlineData", .blob)
                t.column("blobHash", .text)
            }

            // External-content FTS5: the index stores no copy of the text, and
            // synchronize() installs the triggers that keep it in step with
            // clipboardItem through inserts, updates and deletes.
            try db.create(virtualTable: "clipboardItemSearch", using: FTS5()) { t in
                t.synchronize(withTable: "clipboardItem")
                t.column("previewText")
                t.column("fullText")
                t.column("sourceName")
            }
        }

        migrator.registerMigration("v2.thumbnails") { db in
            // Additive: the FTS5 sync triggers name their columns explicitly,
            // so a new one does not disturb them.
            try db.alter(table: "clipboardItem") { t in
                t.add(column: "thumbnail", .blob)
            }
        }

        return migrator
    }
}
