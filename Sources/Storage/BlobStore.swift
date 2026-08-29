import CryptoKit
import Foundation

/// Content-addressed storage for representation payloads that are too big to
/// sit comfortably inside SQLite.
///
/// Small blobs stay inline in the database — SQLite is faster than the
/// filesystem below roughly 100 KB, and thousands of 200-byte files is a poor
/// use of a volume. Anything over `inlineLimit` lands here instead, named by
/// the SHA-256 of its own bytes, which makes identical payloads share one file
/// for free.
final class BlobStore: Sendable {
    /// Representations at or below this size are stored inline in SQLite.
    static let inlineLimit = 32 * 1024

    private let directory: URL

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true)
    }

    /// Writes `data` if it is not already present, and returns its hash.
    @discardableResult
    func store(_ data: Data) throws -> String {
        let hash = SHA256.hash(data: data).hexString
        let url = try location(for: hash, creatingShard: true)
        guard !FileManager.default.fileExists(atPath: url.path) else { return hash }
        // .atomic so a crash mid-write cannot leave a truncated file that would
        // then be trusted forever on the strength of its name.
        try data.write(to: url, options: .atomic)
        return hash
    }

    func load(hash: String) throws -> Data {
        try Data(contentsOf: location(for: hash, creatingShard: false))
    }

    /// Deletes every blob whose hash is not in `hashes`.
    ///
    /// Orphans accumulate whenever retention prunes an item, so this runs as
    /// the last step of a full prune rather than inline with each delete.
    func removeOrphans(keeping hashes: Set<String>) throws -> Int {
        let fileManager = FileManager.default
        let shards = try fileManager.contentsOfDirectory(at: directory,
                                                         includingPropertiesForKeys: nil)
        var removed = 0
        for shard in shards {
            let files = try fileManager.contentsOfDirectory(at: shard,
                                                            includingPropertiesForKeys: nil)
            for file in files where !hashes.contains(file.lastPathComponent) {
                try fileManager.removeItem(at: file)
                removed += 1
            }
            if try fileManager.contentsOfDirectory(at: shard, includingPropertiesForKeys: nil).isEmpty {
                try? fileManager.removeItem(at: shard)
            }
        }
        return removed
    }

    /// Two-character shard prefix. One flat directory with a hundred thousand
    /// entries makes every `readdir` on the volume slow.
    private func location(for hash: String, creatingShard: Bool) throws -> URL {
        let shard = directory.appendingPathComponent(String(hash.prefix(2)))
        if creatingShard {
            try FileManager.default.createDirectory(at: shard,
                                                    withIntermediateDirectories: true)
        }
        return shard.appendingPathComponent(hash)
    }
}
