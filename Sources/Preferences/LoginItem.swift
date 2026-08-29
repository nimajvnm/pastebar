import Observation
import ServiceManagement

/// Launch at login, via `SMAppService`.
///
/// The system owns this state, not us — the user can turn it off in System
/// Settings → General → Login Items without telling the app. So the toggle
/// reads `status` rather than a stored preference, or the checkbox would drift
/// out of step with reality.
@MainActor
@Observable
final class LoginItem {
    private(set) var isEnabled: Bool
    /// Surfaced next to the toggle. Registration fails for unsigned builds run
    /// out of DerivedData, which is confusing enough to deserve the real error.
    private(set) var failure: String?

    init() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) {
        failure = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            failure = error.localizedDescription
        }
        refresh()
    }
}
