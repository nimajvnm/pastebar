import AppKit
import Carbon.HIToolbox
import CoreGraphics
import OSLog

/// Synthesises Command-V into whatever application is frontmost.
///
/// Requires Accessibility trust. Without it `CGEvent.post` fails silently —
/// no error, no exception, the keystroke simply never arrives — so callers
/// must check `AccessibilityPermission` first rather than relying on a return
/// value that cannot exist.
@MainActor
enum Paster {
    private static let log = Logger(subsystem: "com.pastebar.PasteBar",
                                    category: "paste")

    /// How long to wait for the target application to actually come forward.
    /// Generous because we abort rather than paste when it expires, and the
    /// happy path returns as soon as the app is active rather than sleeping.
    private static let activationTimeout: Duration = .milliseconds(800)
    /// How long to wait for the user to let go of the hotkey modifiers.
    private static let modifierReleaseTimeout: Duration = .milliseconds(500)
    /// Settling time after the target is frontmost, before the keystroke.
    private static let settleDelay: Duration = .milliseconds(40)

    /// The modifiers that would change what Command-V means, and so are worth
    /// waiting out. Caps Lock and Function are deliberately absent: they are
    /// states the user is not about to release, and including them — as
    /// `deviceIndependentFlagsMask` does — stalls every paste for the full
    /// timeout on any Mac with Caps Lock on.
    private static let blockingModifiers: NSEvent.ModifierFlags =
        [.command, .shift, .option, .control]

    /// Brings `application` forward and pastes into it.
    static func paste(into application: NSRunningApplication) async {
        // macOS 14 made handing the foreground to another process cooperative.
        // An app that is itself frontmost has to *yield* activation before
        // `activate()` on another app is honoured — otherwise the call is
        // quietly ignored, PasteBar stays in front, and the Command-V below
        // lands in our own window instead of the one the user came from.
        NSApp.yieldActivation(to: application)
        application.activate()

        let cameForward = await waitUntil(timeout: activationTimeout) {
            application.isActive
        }

        // Firing anyway would send the clipboard into whatever *is* frontmost.
        // The entry is already on the pasteboard, so giving up costs the user
        // one Command-V; guessing wrong could paste a password into a chat
        // window. Bail, and leave a trace saying why.
        guard cameForward else {
            log.error("\(application.bundleIdentifier ?? "target", privacy: .public) did not come forward in time; paste skipped")
            return
        }

        // The hotkey is Command-Shift-V, and a user who has not yet released
        // Shift would turn our Command-V into Command-Shift-V — "Paste and
        // Match Style" in most apps. Waiting for a clean modifier state is
        // cheaper than explaining that bug later.
        await waitUntil(timeout: modifierReleaseTimeout) {
            NSEvent.modifierFlags.intersection(blockingModifiers).isEmpty
        }

        try? await Task.sleep(for: settleDelay)
        postCommandV()
        log.info("posted Command-V to \(application.bundleIdentifier ?? "target", privacy: .public)")
    }

    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)

        // Keep the user's own input from interleaving with the synthetic pair.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        let keyCode = KeyboardLayout.keyCode(for: "v",
                                             fallback: CGKeyCode(kVK_ANSI_V))

        guard let keyDown = CGEvent(keyboardEventSource: source,
                                    virtualKey: keyCode,
                                    keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source,
                                  virtualKey: keyCode,
                                  keyDown: false)
        else { return }

        // Assigning flags replaces them wholesale, so whatever the user is
        // physically holding does not leak into the event.
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cgAnnotatedSessionEventTap)
        keyUp.post(tap: .cgAnnotatedSessionEventTap)
    }

    /// Polls `condition` until it holds or the timeout expires.
    ///
    /// Activation is asynchronous and the system offers no completion for it,
    /// so the alternative is a fixed sleep long enough for the slowest app —
    /// which makes every paste feel sluggish to punish the worst case.
    @discardableResult
    private static func waitUntil(timeout: Duration,
                                  _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return condition()
    }
}
