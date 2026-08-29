import KeyboardShortcuts

/// Global hotkeys.
///
/// `KeyboardShortcuts` wraps Carbon's `RegisterEventHotKey`, which is the only
/// way to bind a system-wide key without Accessibility permission. A CGEventTap
/// would also work but costs a TCC prompt we do not need until Phase 4.
extension KeyboardShortcuts.Name {
    /// Command-Shift-V. Shift because plain Command-V must keep working, and V
    /// because the muscle memory is already there.
    static let togglePanel = Self(
        "togglePanel",
        default: .init(.v, modifiers: [.command, .shift])
    )
}
