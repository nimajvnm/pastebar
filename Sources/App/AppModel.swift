import AppKit
import Foundation
import Observation

/// Owns the capture pipeline, the store and the history the UI renders.
@MainActor
@Observable
final class AppModel {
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
            try store.record(content: content, source: source)
        } catch {
            NSLog("PasteBar: failed to record clipboard change: \(error)")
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
