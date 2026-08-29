import AppKit
import SwiftUI

/// The right-hand pane of the panel. Renders the selected entry in whatever
/// form it actually is, rather than the single truncated line the row shows.
struct ContentPreviewView: View {
    let item: ClipboardItem?
    let preview: ContentPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let item {
                body(for: item)
                Divider()
                metadata(for: item)
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func body(for item: ClipboardItem) -> some View {
        if let content = preview.content {
            switch content.kind {
            case .image:    imageView(content)
            case .files:    filesView(content)
            case .richText: richTextView(content)
            case .text:     plainTextView(content)
            }
        } else if preview.isLoading {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // Loaded and empty means the payload could not be read — a blob
            // deleted under us, or a row from a schema we no longer understand.
            Text("Preview unavailable")
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Kinds

    @ViewBuilder
    private func imageView(_ content: ClipboardContent) -> some View {
        if let data = content.representations.first?.data,
           let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(12)
        } else {
            Text("Could not decode image")
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func filesView(_ content: ClipboardContent) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(fileURLs(content), id: \.self) { url in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable()
                            .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(url.lastPathComponent)
                                .lineLimit(1)
                            Text(url.deletingLastPathComponent().path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }

    @ViewBuilder
    private func richTextView(_ content: ClipboardContent) -> some View {
        ScrollView {
            Group {
                if let attributed = attributedString(content) {
                    Text(attributed)
                } else {
                    Text(content.fullText)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }

    private func plainTextView(_ content: ClipboardContent) -> some View {
        ScrollView {
            Text(content.fullText)
                .font(.body.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
    }

    // MARK: - Chrome

    private func metadata(for item: ClipboardItem) -> some View {
        HStack(spacing: 6) {
            if let source = item.source,
               let icon = SourceAppIconCache.shared.icon(for: source.bundleIdentifier) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 12, height: 12)
                Text(source.localizedName)
            }
            Spacer(minLength: 0)
            Text(item.byteCount.formatted(.byteCount(style: .file)))
            Text(item.lastCopiedAt.formatted(date: .abbreviated, time: .shortened))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var placeholder: some View {
        Text("Nothing selected")
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Decoding

    private func fileURLs(_ content: ClipboardContent) -> [URL] {
        guard let list = content.representations
            .first(where: { $0.type == Representation.fileURLList }),
            let joined = String(data: list.data, encoding: .utf8)
        else { return [] }
        return joined.split(separator: "\n").compactMap { URL(string: String($0)) }
    }

    private func attributedString(_ content: ClipboardContent) -> AttributedString? {
        guard let rtf = content.representations
            .first(where: { $0.type == NSPasteboard.PasteboardType.rtf.rawValue })?.data,
            let native = NSAttributedString(rtf: rtf, documentAttributes: nil)
        else { return nil }
        return try? AttributedString(native, including: \.appKit)
    }
}
