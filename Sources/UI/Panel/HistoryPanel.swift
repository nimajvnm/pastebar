import AppKit

/// The floating window the global hotkey summons.
///
/// `.nonactivatingPanel` does not mean "never takes focus" — a background app
/// cannot receive keystrokes at all, so `PanelController` still activates the
/// app and restores the previous one on dismiss. What the style mask buys is
/// that a *click* on the panel does not reorder the user's other windows, and
/// that the panel behaves like a utility surface rather than a document window.
final class HistoryPanel: NSPanel {
    /// The window is transparent so its corners can be rounded, which leaves
    /// nothing drawing the surface the content sits on. The menu bar dropdown
    /// inherits that material from the window the system makes for it; a panel
    /// we construct ourselves has to bring its own.
    private let backdrop: NSVisualEffectView = {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 12
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }()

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

        // Clear plus non-opaque is what lets the rounded backdrop below show
        // through instead of being boxed in by a square opaque frame.
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        contentView = backdrop
    }

    /// Layers `view` over the backdrop. Callers must use this rather than
    /// assigning `contentView`, which would replace the backdrop and leave the
    /// panel see-through again.
    func install(content view: NSView) {
        backdrop.subviews.forEach { $0.removeFromSuperview() }
        view.frame = backdrop.bounds
        view.autoresizingMask = [.width, .height]
        backdrop.addSubview(view)
    }

    /// NSPanel refuses key status in some configurations; a search field that
    /// cannot be typed into would make the whole panel pointless.
    override var canBecomeKey: Bool { true }

    override var canBecomeMain: Bool { false }
}
