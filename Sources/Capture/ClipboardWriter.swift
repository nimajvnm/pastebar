import AppKit

/// Puts a stored `ClipboardContent` back on the system pasteboard.
@MainActor
enum ClipboardWriter {
    static func write(_ content: ClipboardContent,
                      to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()

        if content.kind == .files {
            pasteboard.writeObjects(fileURLs(in: content).map { $0 as NSURL })
            return
        }

        let item = NSPasteboardItem()
        for representation in content.representations {
            item.setData(representation.data, forType: representation.pasteboardType)
        }
        pasteboard.writeObjects([item])
    }

    /// Writes text and nothing else, so the receiving app has no richer
    /// representation to prefer and pastes unstyled.
    static func writePlainText(_ text: String,
                               to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private static func fileURLs(in content: ClipboardContent) -> [URL] {
        guard let list = content.representations
            .first(where: { $0.type == Representation.fileURLList }),
            let joined = String(data: list.data, encoding: .utf8)
        else { return [] }
        return joined.split(separator: "\n").compactMap { URL(string: String($0)) }
    }
}
