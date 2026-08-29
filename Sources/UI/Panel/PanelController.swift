import AppKit
import KeyboardShortcuts
import OSLog
import SwiftUI

/// Summons, positions, and dismisses the history panel, and owns the keyboard
/// navigation that runs while it is on screen.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    /// NSLog from this app never surfaces in the unified log, which is what
    /// made a silent paste failure so hard to pin down. A Logger with our own
    /// subsystem does show up:
    ///   log show --last 5m --predicate 'subsystem == "com.pastebar.PasteBar"'
    private static let log = Logger(subsystem: "com.pastebar.PasteBar",
                                    category: "paste")

    /// Wide enough for the list and the preview pane side by side.
    private static let panelSize = NSSize(width: 720, height: 480)

    private let model: AppModel
    private let openPreferences: () -> Void
    private var panel: HistoryPanel?
    private var keyMonitor: Any?

    /// The app that was frontmost before we activated. Restoring it on dismiss
    /// is what makes the panel feel like an overlay rather than an app switch —
    /// and in Phase 4 it is what makes the synthetic Command-V land in the right
    /// place.
    /// Strong, not weak. The app's own log said `target=none` on a paste that
    /// followed a summon from TextEdit, so the reference was being cleared
    /// between showing the panel and the user choosing a row — which made
    /// `shouldPaste` false and turned every paste into a silent copy.
    /// Retaining a quit app is harmless; `activate` screens it with
    /// `isTerminated` before use.
    private var previousApp: NSRunningApplication?

    /// Guards the paste-time Accessibility prompt so it fires at most once per
    /// launch.
    private var hasPromptedForAccessibility = false

    init(model: AppModel, openPreferences: @escaping () -> Void) {
        self.model = model
        self.openPreferences = openPreferences
        super.init()

        // Carbon delivers hotkeys on the main thread, so this is an assertion
        // about where we already are rather than a hop.
        KeyboardShortcuts.onKeyDown(for: .togglePanel) { [weak self] in
            MainActor.assumeIsolated { self?.toggle() }
        }
    }

    // MARK: - Lifecycle

    func toggle() {
        if panel?.isVisible == true {
            hide(restoringFocus: true)
        } else {
            show()
        }
    }

    func show() {
        // Capture the outgoing app *before* activating ourselves, or we will
        // record PasteBar as the app to return to.
        //
        // Skip ourselves rather than storing nil: summoning the panel while
        // PasteBar is already frontmost — the Settings window, or a panel that
        // was dismissed by a click and left us active — would otherwise aim the
        // paste at a window that is about to close, and the keystroke would go
        // nowhere. Keeping the last real app is what the user meant either way.
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = frontmost
        }

        // Catches a grant the user made — or revoked — since the last summon.
        model.accessibility.refresh()

        model.resetSelection()
        model.history.searchText = ""
        model.history.clearFilters()
        model.history.refreshSources()

        // A fresh panel each time: the search field refocuses via onAppear, and
        // every summon starts from a clean state rather than whatever the last
        // one was left in.
        let panel = HistoryPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize)
        )
        panel.delegate = self
        panel.install(content: NSHostingView(
            rootView: HistoryListView(
                model: model,
                onActivate: { [weak self] item in
                    self?.activate(item, pasteAfterwards: true)
                },
                onDismiss: { [weak self] in self?.hide(restoringFocus: true) },
                onOpenPreferences: { [weak self] in
                    self?.hide(restoringFocus: false)
                    self?.openPreferences()
                },
                showsPreview: true
            )
        ))
        position(panel)
        self.panel = panel

        // `NSApp.activate()` is the modern spelling but it is advisory: macOS 14
        // made activation cooperative and the system routinely declines it for
        // an accessory app woken by a global hotkey. The panel then appears
        // without the app ever coming forward, so it is visible but not key —
        // the search field ignores typing and Return goes to the app behind us.
        // The deprecated form is the one that actually takes the foreground.
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        installKeyMonitor()
    }

    func hide(restoringFocus: Bool) {
        removeKeyMonitor()
        // Drop the delegate first: orderOut fires windowDidResignKey, which
        // would otherwise re-enter hide() with restoringFocus false.
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil

        guard restoringFocus,
              let previousApp,
              previousApp.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return }
        previousApp.activate()
    }

    /// Clicking another app dismisses the panel, but focus is already where the
    /// user put it — reactivating `previousApp` here would fight them.
    func windowDidResignKey(_ notification: Notification) {
        hide(restoringFocus: false)
    }

    // MARK: - Positioning

    /// Spotlight placement: horizontally centred, upper third, on whichever
    /// screen the pointer is on. Multi-display users expect the panel where
    /// they are looking, not where the menu bar happens to live.
    private func position(_ panel: HistoryPanel) {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }

        let size = panel.frame.size
        let origin = NSPoint(
            x: frame.midX - size.width / 2,
            y: max(frame.minY, frame.maxY - size.height - frame.height * 0.18)
        )
        panel.setFrameOrigin(origin)
    }

    // MARK: - Keyboard

    /// Arrow keys and Return have to be intercepted before the responder chain,
    /// because the focused search field would otherwise treat them as text
    /// navigation. A local monitor only sees events already routed to this app,
    /// so it needs no Accessibility permission.
    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.panel?.isKeyWindow == true else { return event }
                return self.handle(event)
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }

    /// Returns nil to swallow the event, or the event to let it through.
    private func handle(_ event: NSEvent) -> NSEvent? {
        // Command-1 through Command-9 paste directly by position.
        if event.modifierFlags.contains(.command),
           let characters = event.charactersIgnoringModifiers,
           let digit = Int(characters),
           (1...9).contains(digit) {
            model.selectedIndex = digit - 1
            activateSelection(pasteAfterwards: true,
                              asPlainText: event.modifierFlags.contains(.shift))
            return nil
        }

        switch event.keyCode {
        case 126:  // up
            model.moveSelection(by: -1)
            return nil
        case 125:  // down
            model.moveSelection(by: 1)
            return nil
        case 36, 76:  // return, enter
            // Option-Return loads the clipboard without firing it, for when
            // the destination is somewhere a keystroke cannot reach.
            // Shift-Return strips formatting on the way out.
            activateSelection(
                pasteAfterwards: !event.modifierFlags.contains(.option),
                asPlainText: event.modifierFlags.contains(.shift))
            return nil
        case 53:  // escape
            // First Escape clears a query, second dismisses. Losing a
            // half-typed search to a reflexive Escape is a small papercut that
            // shows up every single day.
            if model.history.searchText.isEmpty {
                hide(restoringFocus: true)
            } else {
                model.history.searchText = ""
                model.resetSelection()
            }
            return nil
        default:
            return event
        }
    }

    private func activateSelection(pasteAfterwards: Bool,
                                   asPlainText: Bool = false) {
        guard let item = model.selectedItem else { return }
        activate(item, pasteAfterwards: pasteAfterwards, asPlainText: asPlainText)
    }

    /// Copies the entry, and pastes it into the app the user came from when we
    /// are allowed to. Without Accessibility trust this degrades to copy-only,
    /// which still leaves the user one Command-V away from what they wanted.
    private func activate(_ item: ClipboardItem,
                          pasteAfterwards: Bool,
                          asPlainText: Bool = false) {
        let copied = asPlainText
            ? model.copyPlainText(item)
            : model.copyToPasteboard(item)
        guard copied else { return }

        // An app the user quit while the panel was open is no target at all.
        let target: NSRunningApplication? = {
            guard let app = previousApp, !app.isTerminated else { return nil }
            return app
        }()

        let wantsPaste = pasteAfterwards && model.preferences.pastesAutomatically
        let shouldPaste = wantsPaste
            && model.accessibility.isTrusted
            && target != nil

        // When pasting, dismiss *without* restoring focus: Paster activates the
        // target itself and has to observe when that actually completed.
        hide(restoringFocus: !shouldPaste)

        guard shouldPaste, let target else {
            if wantsPaste {
                Self.log.error("copy-only: trusted=\(self.model.accessibility.isTrusted, privacy: .public) target=\(self.previousApp?.bundleIdentifier ?? "none", privacy: .public)")
                if !model.accessibility.isTrusted { reportMissingAccessibility() }
            }
            return
        }
        Task { await Paster.paste(into: target) }
    }

    /// Falling back to copy-only is indistinguishable from the app being
    /// broken: the entry is chosen, the panel closes, and nothing arrives.
    ///
    /// The onboarding banner is deliberately not consulted here. Dismissing an
    /// introduction means "stop explaining the feature", not "never tell me why
    /// the thing I just asked for did not happen".
    private func reportMissingAccessibility() {
        guard !hasPromptedForAccessibility else { return }
        hasPromptedForAccessibility = true

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "PasteBar needs Accessibility access to paste"
        alert.informativeText =
            "The entry is on your clipboard, so Command-V will still work. "
            + "Pressing it for you needs Accessibility access.\n\n"
            + "If PasteBar already looks switched on in System Settings, select "
            + "it, remove it with the minus button, and add it again. The "
            + "permission is tied to the exact app binary, so it stops applying "
            + "after a rebuild while the switch keeps looking on."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            model.accessibility.request()
        }
    }
}
