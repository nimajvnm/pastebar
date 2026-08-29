import Foundation

/// A history row.
///
/// Deliberately payload-free: a list of ten thousand entries must not mean ten
/// thousand blobs resident in memory. The bytes live in `ClipboardContent`,
/// which `ClipboardStore.content(for:)` loads on demand — at paste time, or
/// when a preview pane asks for it.
struct ClipboardItem: Identifiable, Hashable {
    let id: Int64
    let fingerprint: String
    let kind: ClipboardKind
    let previewText: String
    var source: SourceApp?
    let firstCopiedAt: Date
    var lastCopiedAt: Date
    var copyCount: Int
    var isPinned: Bool
    /// Total size of all representations, used by the byte-budget retention rule.
    let byteCount: Int
    /// A few kilobytes at most, so 500 visible rows cost a couple of megabytes
    /// rather than a couple of hundred.
    let thumbnail: Data?
    /// True when the row has indexed text beyond its preview. For an image that
    /// means text recognition found something, which is what gates the
    /// "Copy Text from Image" action. Defaulted so older call sites still build.
    var hasIndexedText: Bool = false
}
