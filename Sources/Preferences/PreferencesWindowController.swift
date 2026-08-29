import AppKit
import SwiftUI

/// Hosts the settings window.
///
/// Managed by hand rather than through SwiftUI's `Settings` scene: opening that
/// scene from an accessory app relies on a private selector, and this app
/// already owns an AppKit window for the panel.
@MainActor
final class PreferencesWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func show() {
        // An LSUIElement app has no menu bar, which means no Edit menu, which
        // means Command-A and Command-C do not work in the text fields below.
        // Becoming a regular app for as long as the window is open is the usual
        // fix, and it also gives the window a Dock icon to return to.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()

        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 380),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "PasteBar Settings"
        window.contentView = NSHostingView(rootView: PreferencesView(model: model))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        // Back to menu-bar-only. Without this the Dock icon would linger for
        // the rest of the session.
        NSApp.setActivationPolicy(.accessory)
    }
}
