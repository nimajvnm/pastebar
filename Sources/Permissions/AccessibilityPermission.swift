import AppKit
import ApplicationServices
import Observation

/// Tracks whether the app is trusted for Accessibility, which is what posting
/// synthetic keystrokes into other applications requires.
///
/// There is no notification when a TCC grant changes, so the only way to notice
/// one is to ask. We poll while untrusted and re-check on demand once trusted,
/// which also covers the user revoking the grant later.
@MainActor
@Observable
final class AccessibilityPermission {
    private(set) var isTrusted: Bool

    /// Set once the user has been sent to System Settings, so the UI can say
    /// "waiting for you over there" rather than repeating the same prompt.
    private(set) var hasRequested = false

    private var timer: Timer?

    init() {
        isTrusted = AXIsProcessTrusted()
        if !isTrusted { startPolling() }
    }

    @discardableResult
    func refresh() -> Bool {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted {
            isTrusted = trusted
            trusted ? stopPolling() : startPolling()
        }
        return trusted
    }

    /// Shows the system prompt and opens System Settings.
    ///
    /// Only ever call this from a user action. An unprompted Accessibility
    /// dialog on first launch is how an app gets deleted.
    func request() {
        hasRequested = true
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        isTrusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if !isTrusted {
            openSystemSettings()
            startPolling()
        }
    }

    func openSystemSettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Polling

    private func startPolling() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.refresh() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }
}
