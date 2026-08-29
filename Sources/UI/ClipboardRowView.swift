import SwiftUI

struct ClipboardRowView: View {
    let item: ClipboardItem
    let isHighlighted: Bool
    /// 1-9 for the first nine rows, shown as the Command-N paste shortcut.
    var positionHint: Int?

    var body: some View {
        HStack(spacing: 8) {
            leadingIcon
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.previewText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 4) {
                    if let source = item.source,
                       let icon = SourceAppIconCache.shared.icon(for: source.bundleIdentifier) {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 11, height: 11)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if item.copyCount > 1 {
                Text("\(item.copyCount)x")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            // Only on the highlighted row: nine permanent badges would be
            // visual noise for a shortcut you learn once.
            if let positionHint, isHighlighted {
                Text("⌘\(positionHint)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 5)
                .fill(isHighlighted ? Color.accentColor.opacity(0.18) : .clear)
        }
        .contentShape(Rectangle())
    }

    /// An image entry shows what it actually is; everything else falls back to
    /// a symbol for its kind.
    @ViewBuilder
    private var leadingIcon: some View {
        if let thumbnail = ThumbnailCache.shared.image(for: item) {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        } else {
            kindIcon.foregroundStyle(.secondary)
        }
    }

    private var kindIcon: Image {
        switch item.kind {
        case .text:     Image(systemName: "text.alignleft")
        case .richText: Image(systemName: "textformat")
        case .image:    Image(systemName: "photo")
        case .files:    Image(systemName: "doc")
        }
    }

    private var subtitle: String {
        let when = item.lastCopiedAt.formatted(.relative(presentation: .numeric))
        guard let name = item.source?.localizedName else { return when }
        return "\(name) · \(when)"
    }
}
