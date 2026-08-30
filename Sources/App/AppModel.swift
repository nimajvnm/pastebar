import AppKit
import Foundation
import Observation
import OSLog

/// Owns the capture pipeline, the store and the history the UI renders.
@MainActor
@Observable
final class AppModel {
    private static let log = Logger(subsystem: "com.pastebar.PasteBar",
                                    category: "model")

    let history: ClipboardHistory
    let preview: ContentPreview
    let preferences: Preferences
    let accessibility = AccessibilityPermission()
    let loginItem = LoginItem()

    /// Dismissing the onboarding banner is remembered: someone who only wants
    /// copy-to-clipboard should not be nagged on every summon.
    var hasDismissedAccessibilityBanner: Bool {
        didSet {
            UserDefaults.standard.set(hasDismissedAccessibilityBanner,
                                      forKey: Self.bannerDismissedKey)
        }
    }

    private static let bannerDismissedKey = "accessibilityBannerDismissed"

    var showsAccessibilityBanner: Bool {
        !accessibility.isTrusted && !hasDismissedAccessibilityBanner
    }

    /// Index of the keyboard-highlighted row. Shared by the panel and the menu
    /// bar dropdown so hover and arrow keys never disagree.
    var selectedIndex: Int = 0

    /// Non-nil when the database could not be opened. The UI surfaces this
    /// instead of a list, because running silently with no persistence looks
    /// like the app is working right up until the user relaunches it.
    private(set) var startupError: String?

    private let store: ClipboardStore?
    private let monitor: ClipboardMonitor
    private var pruneTimer: Timer?

    /// How often the full prune runs. It walks the table and the blob
    /// directory, so it is deliberately infrequent.
    private static let pruneInterval: TimeInterval = 10 * 60

    init() {
        // Bound to a local first: reading self.preferences here would be a use
        // of self before history and store are initialised.
        let preferences = Preferences()
        self.preferences = preferences
        monitor = ClipboardMonitor(preferences: preferences)

        hasDismissedAccessibilityBanner = UserDefaults.standard
            .bool(forKey: Self.bannerDismissedKey)

        let opened: ClipboardStore?
        do {
            opened = try AppDatabase.makeStore()
        } catch {
            opened = nil
            startupError = error.localizedDescription
            NSLog("PasteBar: could not open database: \(error)")
        }

        store = opened
        history = ClipboardHistory(store: opened)
        preview = ContentPreview(store: opened)

        guard opened != nil else { return }

        monitor.onCapture = { [weak self] content, source in
            self?.record(content: content, source: source)
        }
        monitor.start()
        startPruning()
    }

    // MARK: - Capture

    private func record(content: ClipboardContent, source: SourceApp?) {
        guard let store else { return }
        do {
            let id = try store.record(content: content, source: source)
            recogniseText(for: id, in: content)
        } catch {
            Self.log.error("failed to record clipboard change: \(error, privacy: .public)")
        }
    }

    /// Reads any text in a copied image and files it under the entry's
    /// `fullText`, which the FTS5 index already covers — so screenshots become
    /// searchable by their contents.
    ///
    /// Deliberately after the insert and off the main actor: recognition takes
    /// long enough to be felt, and the entry must appear in the list the
    /// instant it is copied whether or not it holds any text.
    private func recogniseText(for itemID: Int64, in content: ClipboardContent) {
        guard itemID != 0,
              content.kind == .image,
              content.fullText.isEmpty,
              let imageData = content.representations.first?.data
        else { return }

        Task.detached(priority: .utility) { [store] in
            let text = await TextRecognizer.text(in: imageData)
            guard !text.isEmpty else { return }
            try? store?.setFullText(text, itemID: itemID)
        }
    }

    // MARK: - Selection

    var selectedItem: ClipboardItem? {
        history.items.indices.contains(selectedIndex) ? history.items[selectedIndex] : nil
    }

    /// Clamps rather than wraps. Wrapping from the bottom of a long history back
    /// to the top is disorienting when you are holding the arrow key down.
    func moveSelection(by delta: Int) {
        let count = history.items.count
        guard count > 0 else {
            selectedIndex = 0
            return
        }
        selectedIndex = min(max(0, selectedIndex + delta), count - 1)
    }

    func resetSelection() {
        selectedIndex = 0
        syncPreview()
    }

    /// Called by the view whenever the selection or the list itself moves.
    /// Driving it from a `didSet` would miss the case where items arrive after
    /// the index is already sitting at zero.
    func syncPreview() {
        preview.show(selectedItem)
    }

    // MARK: - Paste

    /// Puts an entry on the system pasteboard. Returns false when the payload
    /// could not be loaded, so callers do not go on to paste stale contents.
    ///
    /// Actually pasting is `PanelController`'s job, because it is the thing
    /// that knows which application to hand focus back to.
    @discardableResult
    func copyToPasteboard(_ item: ClipboardItem) -> Bool {
        guard let store, let content = try? store.content(for: item.id) else {
            return false
        }

        ClipboardWriter.write(content)
        // Order matters: suppress *after* the write, so we read the new count.
        monitor.suppressCurrentChange()

        // Record it anyway, so re-copying an old entry moves it back to the top.
        record(content: content, source: item.source)
        return true
    }

    /// Puts an entry on the pasteboard as unstyled text.
    ///
    /// Unlike `copyToPasteboard` this does not record: the entry it came from
    /// is already in history, and filing a second, near-identical row every
    /// time someone strips formatting would bury the list.
    @discardableResult
    func copyPlainText(_ item: ClipboardItem) -> Bool {
        guard let store,
              let content = try? store.content(for: item.id),
              let text = content.plainText
        else { return false }

        ClipboardWriter.writePlainText(text)
        monitor.suppressCurrentChange()
        return true
    }

    /// Applies `transform` and leaves the result on the pasteboard.
    @discardableResult
    func copyTransformed(_ item: ClipboardItem,
                         using transform: ContentTransform) -> Bool {
        guard let store,
              let content = try? store.content(for: item.id),
              let text = content.plainText,
              let transformed = transform.apply(to: text)
        else { return false }

        ClipboardWriter.writePlainText(transformed)
        monitor.suppressCurrentChange()
        return true
    }

    /// The transforms to offer for `item`, decided purely from data already in
    /// memory.
    ///
    /// This is called from inside `.contextMenu`, which SwiftUI builds during
    /// layout for *every visible row* — not when the menu is opened. Loading
    /// payloads here read blobs off disk on the main thread for rows nobody
    /// asked about, and any failure in that work took the whole app down.
    /// `copyTransformed` does the real check when one is actually chosen.
    func transforms(for item: ClipboardItem) -> [ContentTransform] {
        ContentTransform.allCases.filter {
            $0.appliesTo(kind: item.kind, previewText: item.previewText)
        }
    }

    /// Whether to offer "Copy Text from Image", without reading the text. The
    /// flag rides along on the row, so this stays free.
    func hasRecognisedText(for item: ClipboardItem) -> Bool {
        item.kind == .image && item.hasIndexedText
    }

    /// Text recognised from a copied image, if any was found.
    func recognisedText(for item: ClipboardItem) -> String? {
        guard item.kind == .image, item.hasIndexedText, let store
        else { return nil }
        guard let text = try? store.fullText(for: item.id), !text.isEmpty
        else { return nil }
        return text
    }

    @discardableResult
    func copyRecognisedText(_ item: ClipboardItem) -> Bool {
        guard let text = recognisedText(for: item) else { return false }
        ClipboardWriter.writePlainText(text)
        monitor.suppressCurrentChange()
        return true
    }

    // MARK: - Retention

    private func startPruning() {
        prune()
        let timer = Timer(timeInterval: Self.pruneInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        pruneTimer = timer
    }

    #if DEBUG
    /// Fills the history so the Phase 2 exit criteria can actually be checked —
    /// search latency and retention behaviour only become interesting at a
    /// scale nobody reaches by copying things by hand.
    func seedSampleData(count: Int = 10_000) {
        guard let store else { return }
        Task.detached(priority: .utility) {
            let words = ["invoice", "shipping", "kubernetes", "refactor", "quarterly",
                         "password reset", "staging", "migration", "endpoint", "latency"]
            let contents = (0..<count).map { index -> ClipboardContent in
                let text = "\(words.randomElement()!) \(words.randomElement()!) #\(index)"
                let data = Data(text.utf8)
                return ClipboardContent(
                    kind: .text,
                    representations: [Representation(
                        type: NSPasteboard.PasteboardType.string.rawValue, data: data)],
                    previewText: text,
                    fullText: text,
                    canonicalPayload: data
                )
            }
            // One transaction, not ten thousand. Going through record() here
            // would also run the count prune on every insert, which turns
            // seeding into an O(n^2) crawl.
            try? store.seed(contents)
        }
    }
    #endif

    private func prune() {
        guard let store else { return }
        // Off the main actor: this touches the filesystem and can walk a large
        // table, neither of which should block the menu bar.
        Task.detached(priority: .utility) {
            do {
                try store.pruneFully()
            } catch {
                NSLog("PasteBar: prune failed: \(error)")
            }
        }
    }
}
