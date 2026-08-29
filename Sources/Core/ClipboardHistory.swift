import Foundation
import GRDB
import Observation

/// The list the UI binds to, kept in step with the database.
///
/// Reads go through `ValueObservation` rather than an explicit reload after
/// each write. That means retention pruning, deletes and pins all show up in
/// the list without anyone remembering to refresh, which is the class of bug
/// that otherwise appears once the timer-driven prune lands.
///
/// `store` is optional so that a database that failed to open leaves an empty,
/// inert list rather than requiring a stub store to exist.
@MainActor
@Observable
final class ClipboardHistory {
    /// Pinned first, then newest. Capped at `pageSize`.
    private(set) var items: [ClipboardItem] = []

    /// Set from the search field. Changing it restarts the observation.
    var searchText: String = "" {
        didSet {
            guard searchText != oldValue else { return }
            scheduleObservationRestart()
        }
    }

    /// Narrows the list to one kind. Nil means everything.
    var kindFilter: ClipboardKind? {
        didSet {
            guard kindFilter != oldValue else { return }
            scheduleObservationRestart()
        }
    }

    /// Bundle identifier of the app a copy came from. Nil means any app.
    var sourceFilter: String? {
        didSet {
            guard sourceFilter != oldValue else { return }
            scheduleObservationRestart()
        }
    }

    /// Apps seen in history, for the filter menu. Refreshed when the panel
    /// opens rather than observed: it changes far more slowly than the list.
    private(set) var sources: [SourceApp] = []

    var hasActiveFilter: Bool { kindFilter != nil || sourceFilter != nil }

    /// How many rows the list holds. The panel shows a few dozen at a time; a
    /// larger window just means more scrolling before results run out.
    var pageSize: Int = 500

    private let store: ClipboardStore?
    private var cancellable: AnyDatabaseCancellable?
    private var restartTask: Task<Void, Never>?

    init(store: ClipboardStore?) {
        self.store = store
        restartObservation()
    }

    // MARK: - Mutations

    func setPinned(_ isPinned: Bool, for item: ClipboardItem) {
        try? store?.setPinned(isPinned, itemID: item.id)
    }

    func delete(_ item: ClipboardItem) {
        try? store?.delete(itemID: item.id)
    }

    func deleteUnpinned() {
        try? store?.deleteUnpinned()
    }

    func clearFilters() {
        kindFilter = nil
        sourceFilter = nil
    }

    func refreshSources() {
        guard let store else { return }
        sources = (try? store.database.read { try store.sources($0) }) ?? []
    }

    // MARK: - Observation

    /// Debounced so a burst of keystrokes tears down and rebuilds the
    /// observation once, not once per character.
    private func scheduleObservationRestart() {
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            self?.restartObservation()
        }
    }

    private func restartObservation() {
        cancellable?.cancel()
        cancellable = nil
        guard let store else { return }

        let query = searchText
        let limit = pageSize
        // Rich text rides along with plain: the split is about what sits on
        // the pasteboard, not about what the user thinks they copied, and
        // hiding styled text under "Text" would just look like data loss.
        let kinds: [ClipboardKind]? = switch kindFilter {
        case .none: nil
        case .text: [.text, .richText]
        case .some(let only): [only]
        }
        let source = sourceFilter

        let observation = ValueObservation.tracking { db in
            try store.fetchItems(db,
                                 query: query,
                                 kinds: kinds,
                                 sourceBundleIdentifier: source,
                                 limit: limit)
        }

        // .immediate delivers the first value synchronously on this (main)
        // thread, so switching queries does not blank the list for a frame.
        cancellable = observation.start(
            in: store.database,
            scheduling: .immediate,
            onError: { error in
                NSLog("PasteBar: history observation failed: \(error)")
            },
            onChange: { [weak self] items in
                self?.items = items
            }
        )
    }
}
