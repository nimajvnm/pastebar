import Carbon.HIToolbox
import CoreGraphics

/// Resolves a character to the key code that produces it under the user's
/// current keyboard layout.
///
/// Hardcoding `kVK_ANSI_V` (9) is the usual shortcut, and it is wrong for
/// anyone on Dvorak, Colemak, or any layout that moves V. Applications bind
/// Command-V to the *character* V, so a synthetic event has to carry the key
/// code that produces V on the layout in force right now.
@MainActor
enum KeyboardLayout {
    /// Cached because `UCKeyTranslate` over 128 key codes is not free, and the
    /// layout rarely changes. Invalidated when the input source does.
    private static var cache: [Character: CGKeyCode] = [:]
    private static var cachedLayoutIdentifier: String?

    static func keyCode(for character: Character, fallback: CGKeyCode) -> CGKeyCode {
        invalidateIfLayoutChanged()
        if let cached = cache[character] { return cached }
        guard let resolved = lookUp(character) else { return fallback }
        cache[character] = resolved
        return resolved
    }

    private static func invalidateIfLayoutChanged() {
        let identifier = currentLayoutIdentifier()
        guard identifier != cachedLayoutIdentifier else { return }
        cachedLayoutIdentifier = identifier
        cache.removeAll()
    }

    private static func currentLayoutIdentifier() -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func lookUp(_ character: Character) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }

        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        let target = String(character)
        let keyboardType = UInt32(LMGetKbdType())

        return data.withUnsafeBytes { buffer -> CGKeyCode? in
            guard let layout = buffer.baseAddress?
                .assumingMemoryBound(to: UCKeyboardLayout.self)
            else { return nil }

            for keyCode in 0..<CGKeyCode(128) {
                var deadKeyState: UInt32 = 0
                var characters = [UniChar](repeating: 0, count: 4)
                var length = 0

                let status = UCKeyTranslate(
                    layout,
                    UInt16(keyCode),
                    UInt16(kUCKeyActionDown),
                    0,                                      // no modifiers
                    keyboardType,
                    UInt32(kUCKeyTranslateNoDeadKeysBit),
                    &deadKeyState,
                    characters.count,
                    &length,
                    &characters
                )

                guard status == noErr, length > 0 else { continue }
                if String(utf16CodeUnits: characters, count: length) == target {
                    return keyCode
                }
            }
            return nil
        }
    }
}
