import AppKit
import Foundation

/// Something useful to do with an entry, inferred from what the text looks like.
///
/// Detection runs against `previewText`, which is already in memory for every
/// row. Loading the full payload to build a context menu would mean touching the
/// blob store for entries the user only right-clicked by accident.
enum SmartAction: Identifiable {
    case openLink(URL)
    case composeEmail(String)
    /// A colour literal, offered in whichever notation it is *not* already in.
    case convertColour(from: String, to: String)

    var id: String {
        switch self {
        case .openLink(let url): "link:\(url.absoluteString)"
        case .composeEmail(let address): "mail:\(address)"
        case .convertColour(let from, let to): "colour:\(from):\(to)"
        }
    }

    var title: String {
        switch self {
        case .openLink(let url): "Open \(url.host() ?? "Link")"
        case .composeEmail(let address): "Email \(address)"
        case .convertColour(_, let to): "Copy as \(to)"
        }
    }

    var systemImage: String {
        switch self {
        case .openLink: "safari"
        case .composeEmail: "envelope"
        case .convertColour: "eyedropper"
        }
    }

    @MainActor
    func perform() {
        switch self {
        case .openLink(let url):
            NSWorkspace.shared.open(url)
        case .composeEmail(let address):
            guard let url = URL(string: "mailto:\(address)") else { return }
            NSWorkspace.shared.open(url)
        case .convertColour(_, let to):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(to, forType: .string)
        }
    }

    // MARK: - Detection

    /// Built once. Detection runs for every visible row on every layout pass,
    /// and constructing a detector each time is not free.
    private static let linkDetector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// At most one action per category, because a menu that grows with the
    /// number of links in a paragraph stops being a menu.
    static func detect(in text: String) -> [SmartAction] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 8_000 else { return [] }

        var actions: [SmartAction] = []
        if let colour = colourAction(in: trimmed) { actions.append(colour) }

        guard let detector = Self.linkDetector else { return actions }

        let range = NSRange(trimmed.startIndex..., in: trimmed)
        var seenLink = false
        var seenMail = false
        for match in detector.matches(in: trimmed, range: range) {
            guard let url = match.url else { continue }
            if url.scheme == "mailto" {
                guard !seenMail else { continue }
                seenMail = true
                actions.append(.composeEmail(url.absoluteString
                    .replacingOccurrences(of: "mailto:", with: "")))
            } else {
                guard !seenLink else { continue }
                seenLink = true
                actions.append(.openLink(url))
            }
        }
        return actions
    }

    /// Only whole-string colours. A hex code buried in a paragraph of prose is
    /// far more likely to be an id than something anyone wants to convert.
    private static func colourAction(in text: String) -> SmartAction? {
        if let hex = text.wholeMatchOfHexColour {
            let (r, g, b) = hex
            return .convertColour(from: text, to: "rgb(\(r), \(g), \(b))")
        }
        if let rgb = text.wholeMatchOfRGBColour {
            let (r, g, b) = rgb
            let hex = String(format: "#%02X%02X%02X", r, g, b)
            return .convertColour(from: text, to: hex)
        }
        return nil
    }
}

private extension String {
    /// `#rgb` and `#rrggbb`, with or without the hash.
    var wholeMatchOfHexColour: (Int, Int, Int)? {
        let body = hasPrefix("#") ? String(dropFirst()) : self
        guard body.count == 3 || body.count == 6,
              body.allSatisfy(\.isHexDigit)
        else { return nil }

        let expanded = body.count == 3
            ? body.flatMap { [$0, $0] }.map(String.init).joined()
            : body
        let bytes = stride(from: 0, to: 6, by: 2).compactMap { offset -> Int? in
            let start = expanded.index(expanded.startIndex, offsetBy: offset)
            let end = expanded.index(start, offsetBy: 2)
            return Int(expanded[start..<end], radix: 16)
        }
        guard bytes.count == 3 else { return nil }
        return (bytes[0], bytes[1], bytes[2])
    }

    /// `rgb(r, g, b)`, which is the other half of the copy-paste loop between
    /// a design tool and a stylesheet.
    var wholeMatchOfRGBColour: (Int, Int, Int)? {
        let lowered = lowercased().replacingOccurrences(of: " ", with: "")
        guard lowered.hasPrefix("rgb("), lowered.hasSuffix(")") else { return nil }
        let body = lowered.dropFirst(4).dropLast()
        let parts = body.split(separator: ",").compactMap { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ (0...255).contains($0) })
        else { return nil }
        return (parts[0], parts[1], parts[2])
    }
}
