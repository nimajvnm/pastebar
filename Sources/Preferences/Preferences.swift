import AppKit
import Foundation
import Observation

enum PreferenceKey {
    static let pastesAutomatically = "pastesAutomatically"
    static let excludedBundleIdentifiers = "excludedBundleIdentifiers"
    static let maxItems = "retentionMaxItems"
    static let maxAgeDays = "retentionMaxAgeDays"
    static let maxTotalMegabytes = "retentionMaxTotalMegabytes"
    static let showsMenuBarIcon = "showsMenuBarIcon"
    static let showsDockIcon = "showsDockIcon"
}

/// User-facing settings, mirrored into `UserDefaults` on write.
///
/// Stored properties rather than computed ones so `@Observable` can see the
/// changes; `UserDefaults` is the durable copy, not the source the UI reads.
@MainActor
@Observable
final class Preferences {
    /// Applied by `PasteBarApp` before anything reads a value.
    static let registrationDefaults: [String: Any] = [
        PreferenceKey.pastesAutomatically: true,
        PreferenceKey.excludedBundleIdentifiers: [String](),
        PreferenceKey.maxItems: 10_000,
        PreferenceKey.maxAgeDays: 30,
        PreferenceKey.maxTotalMegabytes: 512,
        PreferenceKey.showsMenuBarIcon: false,
        PreferenceKey.showsDockIcon: true,
    ]

    private let defaults: UserDefaults

    /// When false, activating an entry only loads the clipboard. Some people
    /// genuinely prefer to press Command-V themselves.
    var pastesAutomatically: Bool {
        didSet { defaults.set(pastesAutomatically, forKey: PreferenceKey.pastesAutomatically) }
    }

    /// The panel and its hotkey are the real interface, so the status item is
    /// optional. With this off and `LSUIElement` set, PasteBar has no visible
    /// surface at all — Quit lives in the panel footer.
    var showsMenuBarIcon: Bool {
        didSet { defaults.set(showsMenuBarIcon, forKey: PreferenceKey.showsMenuBarIcon) }
    }

    /// `LSUIElement` starts every launch as an accessory, which is what keeps
    /// PasteBar out of the Dock and the app switcher. Promoting the activation
    /// policy at runtime is the only way to show a Dock icon without giving up
    /// that default, and it takes effect immediately — no relaunch.
    var showsDockIcon: Bool {
        didSet {
            defaults.set(showsDockIcon, forKey: PreferenceKey.showsDockIcon)
            Self.applyActivationPolicy(showsDockIcon)
        }
    }

    static func applyActivationPolicy(_ showsDockIcon: Bool) {
        NSApplication.shared.setActivationPolicy(showsDockIcon ? .regular : .accessory)
    }

    /// Apps whose copies are never recorded, on top of the type-based rules in
    /// `PrivacyFilter` that no setting can switch off.
    var excludedBundleIdentifiers: [String] {
        didSet {
            defaults.set(excludedBundleIdentifiers,
                         forKey: PreferenceKey.excludedBundleIdentifiers)
        }
    }

    /// 0 means unlimited, for all three retention caps.
    var maxItems: Int {
        didSet { defaults.set(maxItems, forKey: PreferenceKey.maxItems) }
    }

    var maxAgeDays: Int {
        didSet { defaults.set(maxAgeDays, forKey: PreferenceKey.maxAgeDays) }
    }

    var maxTotalMegabytes: Int {
        didSet { defaults.set(maxTotalMegabytes, forKey: PreferenceKey.maxTotalMegabytes) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pastesAutomatically = defaults.bool(forKey: PreferenceKey.pastesAutomatically)
        showsMenuBarIcon = defaults.bool(forKey: PreferenceKey.showsMenuBarIcon)
        showsDockIcon = defaults.bool(forKey: PreferenceKey.showsDockIcon)
        excludedBundleIdentifiers = defaults
            .stringArray(forKey: PreferenceKey.excludedBundleIdentifiers) ?? []
        maxItems = defaults.integer(forKey: PreferenceKey.maxItems)
        maxAgeDays = defaults.integer(forKey: PreferenceKey.maxAgeDays)
        maxTotalMegabytes = defaults.integer(forKey: PreferenceKey.maxTotalMegabytes)
    }

    var excludedSet: Set<String> { Set(excludedBundleIdentifiers) }

    func exclude(_ bundleIdentifier: String) {
        guard !excludedBundleIdentifiers.contains(bundleIdentifier) else { return }
        excludedBundleIdentifiers.append(bundleIdentifier)
    }

    func include(_ bundleIdentifier: String) {
        excludedBundleIdentifiers.removeAll { $0 == bundleIdentifier }
    }
}

extension RetentionPolicy {
    /// Read fresh at prune time rather than captured at launch, so changing a
    /// limit in preferences takes effect without a restart.
    ///
    /// Reads `UserDefaults` directly instead of `Preferences` because the prune
    /// runs off the main actor.
    static func fromDefaults(_ defaults: UserDefaults = .standard) -> RetentionPolicy {
        let items = defaults.integer(forKey: PreferenceKey.maxItems)
        let days = defaults.integer(forKey: PreferenceKey.maxAgeDays)
        let megabytes = defaults.integer(forKey: PreferenceKey.maxTotalMegabytes)

        return RetentionPolicy(
            maxItems: items > 0 ? items : .max,
            maxAge: days > 0 ? TimeInterval(days) * 86_400 : .greatestFiniteMagnitude,
            maxTotalBytes: megabytes > 0 ? megabytes * 1024 * 1024 : .max
        )
    }
}
