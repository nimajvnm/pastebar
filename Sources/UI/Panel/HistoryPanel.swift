import AppKit

/// The floating window the global hotkey summons.
///
/// `.nonactivatingPanel` does not mean "never takes focus" — a background app
/// cannot receive keystrokes at all, so `PanelController` still activates the
/// app and restores the previous one on dismiss. What the style mask buys is
/// that a *click* on the panel does not reorder the user's other windows, and
/// that the panel behaves like a utility surface rather than a document window.
final class HistoryPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating

        // Follow the user across Spaces and sit above full-screen apps instead
        // of yanking them back to the desktop.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        for button in [NSWindow.ButtonType.closeButton,
                       .miniaturizeButton,
                       .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }

        // We drive dismissal ourselves so we can restore focus deliberately.
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        backgroundColor = .clear
    }

    /// NSPanel refuses key status in some configurations; a search field that
    /// cannot be typed into would make the whole panel pointless.
    override var canBecomeKey: Bool { true }

    override var canBecomeMain: Bool { false }
}
