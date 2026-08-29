import SwiftUI

@main
struct PasteBarApp: App {
    @State private var model: AppModel
    @State private var panel: PanelController
    @State private var preferences: PreferencesWindowController

    init() {
        // Before anything reads a value, including AppModel's store.
        UserDefaults.standard.register(defaults: Preferences.registrationDefaults)

        let model = AppModel()
        let preferences = PreferencesWindowController(model: model)
        _model = State(initialValue: model)
        _preferences = State(initialValue: preferences)
        // The controller registers the global hotkey in its initialiser, so it
        // has to exist for the whole app lifetime — not be created lazily when
        // some view first appears.
        _panel = State(initialValue: PanelController(
            model: model,
            openPreferences: { preferences.show() }
        ))
    }

    var body: some Scene {
        MenuBarExtra {
            // Copy-only from the menu bar: opening this dropdown means clicking
            // the status item, which already made PasteBar frontmost, so there
            // is no earlier app to paste into.
            HistoryListView(
                model: model,
                onActivate: { model.copyToPasteboard($0) },
                onOpenPreferences: { preferences.show() }
            )
            .frame(width: 340, height: 420)
        } label: {
            Image(systemName: "doc.on.clipboard")
        }
        // .window rather than .menu: a menu cannot host a search field, and this
        // is the same view the floating panel uses.
        .menuBarExtraStyle(.window)
    }
}
