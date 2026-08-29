import AppKit
import Foundation

/// Watches `NSPasteboard.general` for changes.
///
/// macOS posts no notification when the pasteboard changes, so polling
/// `changeCount` is the only option — every clipboard manager on the platform
/// does this. `changeCount` is a cheap read; the expensive part is decoding the
/// contents, which only happens when the count actually moves.
@MainActor
final class ClipboardMonitor {
    /// Called on the main actor for each accepted change.
    var onCapture: ((ClipboardContent, SourceApp?) -> Void)?

    private let pasteboard: NSPasteboard
    private let preferences: Preferences
    private let interval: TimeInterval
    private var timer: Timer?
    private var lastChangeCount: Int
    /// A `changeCount` value we wrote ourselves and must not re-record.
    private var suppressedChangeCount: Int = -1

    init(preferences: Preferences,
         pasteboard: NSPasteboard = .general,
         interval: TimeInterval = 0.3) {
        self.preferences = preferences
        self.pasteboard = pasteboard
        self.interval = interval
        self.lastChangeCount = pasteboard.changeCount
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = interval / 3
        // .common, not .default: a timer on the default mode stops firing while
        // a menu is tracking or a window is being dragged, which is exactly when
        // a menu bar app is on screen.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Call immediately *after* writing to the pasteboard from within the app.
    ///
    /// Our own write bumps `changeCount` like any other, so without this every
    /// paste-back would be recorded as a fresh copy and the history would churn.
    func suppressCurrentChange() {
        suppressedChangeCount = pasteboard.changeCount
    }

    private func poll() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount

        guard changeCount != suppressedChangeCount else { return }

        // Capture the source before reading: decoding can take long enough for
        // focus to move.
        let source = SourceApp.frontmost()
        // Read the exclusion set per poll: a change in preferences applies to
        // the very next copy, not the next launch.
        guard let content = PasteboardReader.read(pasteboard,
                                                  source: source,
                                                  excluding: preferences.excludedSet)
        else { return }
        onCapture?(content, source)
    }
}
