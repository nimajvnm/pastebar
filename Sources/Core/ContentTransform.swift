import AppKit
import Foundation

/// A reversible-in-spirit edit applied to an entry's text on its way back to
/// the pasteboard.
///
/// Transforms deliberately do not create history entries. The source entry is
/// already recorded, and adding a near-identical row every time someone pastes
/// without formatting would bury the history in noise.
enum ContentTransform: String, CaseIterable, Identifiable {
    case plainText
    case trimmed
    case upperCase
    case lowerCase
    case prettyJSON

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plainText: "Paste as Plain Text"
        case .trimmed: "Trim Whitespace"
        case .upperCase: "UPPERCASE"
        case .lowerCase: "lowercase"
        case .prettyJSON: "Format JSON"
        }
    }

    var systemImage: String {
        switch self {
        case .plainText: "textformat"
        case .trimmed: "scissors"
        case .upperCase: "characters.uppercase"
        case .lowerCase: "characters.lowercase"
        case .prettyJSON: "curlybraces"
        }
    }

    /// Cheap applicability test, safe to call while building a menu.
    ///
    /// Menus are constructed during view layout for every visible row, so this
    /// must not touch the store. It decides from the kind and the preview text
    /// alone and errs toward offering the item; `apply(to:)` re-checks against
    /// the real payload when one is actually chosen.
    func appliesTo(kind: ClipboardKind, previewText: String) -> Bool {
        switch self {
        case .plainText:
            return kind == .richText
        case .trimmed, .upperCase, .lowerCase:
            return kind == .text || kind == .richText
        case .prettyJSON:
            guard kind == .text || kind == .richText else { return false }
            // previewText is truncated, but never at the front, so the opening
            // brace is always intact.
            let first = previewText
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .first
            return first == "{" || first == "["
        }
    }

    /// Returns nil when the transform does not apply — asking to format
    /// something that is not JSON should leave the menu item out rather than
    /// silently hand back the input unchanged.
    func apply(to text: String) -> String? {
        switch self {
        case .plainText:
            return text
        case .trimmed:
            let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return result == text ? nil : result
        case .upperCase:
            let result = text.uppercased()
            return result == text ? nil : result
        case .lowerCase:
            let result = text.lowercased()
            return result == text ? nil : result
        case .prettyJSON:
            return Self.prettyPrintedJSON(text)
        }
    }

    /// `.sortedKeys` so the same object always formats identically; diffing two
    /// pasted payloads is most of why anyone reaches for this.
    ///
    /// Only whole objects and arrays are accepted. Reading with
    /// `.fragmentsAllowed` turns a bare `648445` into an NSNumber, and writing
    /// that back raises `NSInvalidArgumentException` — an Objective-C exception
    /// that `try?` cannot catch and that terminates the process.
    private static func prettyPrintedJSON(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == "{" || trimmed.first == "[",
              let data = trimmed.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(parsed),
              let pretty = try? JSONSerialization.data(
                  withJSONObject: parsed,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let result = String(data: pretty, encoding: .utf8)
        else { return nil }
        return result
    }
}
