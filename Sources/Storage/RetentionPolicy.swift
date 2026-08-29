import Foundation

/// Bounds on how much history is kept. Pinned items are exempt from all three.
struct RetentionPolicy: Sendable, Equatable {
    var maxItems: Int
    var maxAge: TimeInterval
    var maxTotalBytes: Int

    static let `default` = RetentionPolicy(
        maxItems: 10_000,
        maxAge: 60 * 60 * 24 * 30,          // 30 days
        maxTotalBytes: 512 * 1024 * 1024    // 512 MB
    )

    /// A policy that never prunes, for tests.
    static let unlimited = RetentionPolicy(maxItems: .max,
                                           maxAge: .greatestFiniteMagnitude,
                                           maxTotalBytes: .max)
}
