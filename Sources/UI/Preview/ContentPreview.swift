import AppKit
import Observation

/// Loads the full payload for whichever entry is selected.
///
/// Separate from `ClipboardHistory` because the two have opposite cost
/// profiles: the list is metadata for hundreds of rows, this is megabytes for
/// exactly one. Loads are debounced and cancellable, so holding the down arrow
/// scrolls through a hundred entries and reads exactly one of them.
@MainActor
@Observable
final class ContentPreview {
    private(set) var itemID: Int64?
    private(set) var content: ClipboardContent?
    private(set) var isLoading = false

    private let store: ClipboardStore?
    private var task: Task<Void, Never>?

    /// Long enough that arrow-key scrolling does not touch the disk, short
    /// enough that a deliberate pause feels immediate.
    private static let debounce: Duration = .milliseconds(120)

    init(store: ClipboardStore?) {
        self.store = store
    }

    func show(_ item: ClipboardItem?) {
        guard item?.id != itemID else { return }

        task?.cancel()
        itemID = item?.id
        content = nil

        guard let item, let store else {
            isLoading = false
            return
        }

        isLoading = true
        task = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }

            // Off the main actor: this can pull a multi-megabyte blob off disk.
            let loaded = await Task.detached(priority: .userInitiated) {
                try? store.content(for: item.id)
            }.value

            guard !Task.isCancelled, let self, self.itemID == item.id else { return }
            self.content = loaded
            self.isLoading = false
        }
    }
}

/// Rows redraw constantly; decoding the same PNG each time is wasted work.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let cache = NSCache<NSNumber, NSImage>()

    init() {
        cache.countLimit = 400
    }

    func image(for item: ClipboardItem) -> NSImage? {
        guard let data = item.thumbnail else { return nil }
        let key = NSNumber(value: item.id)
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
