import AppKit

/// The app that was frontmost when a copy was observed.
///
/// This is an approximation, not a guarantee: the pasteboard records no owner,
/// so we attribute the change to whatever app had focus at poll time. It is
/// wrong in the rare case where a background process writes the pasteboard,
/// and right essentially every other time.
struct SourceApp: Hashable, Identifiable {
    let bundleIdentifier: String
    let localizedName: String

    var id: String { bundleIdentifier }

    @MainActor
    static func frontmost() -> SourceApp? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleIdentifier = app.bundleIdentifier
        else { return nil }
        return SourceApp(bundleIdentifier: bundleIdentifier,
                         localizedName: app.localizedName ?? bundleIdentifier)
    }
}

/// Icons are resolved from disk, so cache them. Bundle IDs are few and stable.
@MainActor
final class SourceAppIconCache {
    static let shared = SourceAppIconCache()

    private var cache: [String: NSImage] = [:]

    func icon(for bundleIdentifier: String) -> NSImage? {
        if let cached = cache[bundleIdentifier] { return cached }
        guard let url = NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: bundleIdentifier)
        else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleIdentifier] = icon
        return icon
    }
}
