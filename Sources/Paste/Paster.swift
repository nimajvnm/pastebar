import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Synthesises Command-V into whatever application is frontmost.
///
/// Requires Accessibility trust. Without it `CGEvent.post` fails silently —
/// no error, no exception, the keystroke simply never arrives — so callers
/// must check `AccessibilityPermission` first rather than relying on a return
/// value that cannot exist.
@MainActor
enum Paster {
    /// How long to wait for the target application to actually come forward.
    private static let activationTimeout: Duration = .milliseconds(400)
    /// How long to wait for the user to let go of the hotkey modifiers.
    private static let modifierReleaseTimeout: Duration = .milliseconds(500)
    /// Settling time after the target is frontmost, before the keystroke.
    private static let settleDelay: Duration = .milliseconds(40)

    /// Brings `application` forward and pastes into it.
    static func paste(into application: NSRunningApplication) async {
        application.activate()

        await waitUntil(timeout: activationTimeout) {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
                == application.processIdentifier
        }

        // The hotkey is Command-Shift-V, and a user who has not yet released
        // Shift would turn our Command-V into Command-Shift-V — "Paste and
        // Match Style" in most apps. Waiting for a clean modifier state is
        // cheaper than explaining that bug later.
        await waitUntil(timeout: modifierReleaseTimeout) {
            NSEvent.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .isEmpty
        }

        try? await Task.sleep(for: settleDelay)
        postCommandV()
    }

    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)

        // Keep the user's own input from interleaving with the synthetic pair.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalPointingDeviceEvents],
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
    private static func waitUntil(timeout: Duration,
                                  _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }
}
