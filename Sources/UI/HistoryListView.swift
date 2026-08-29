import SwiftUI

/// The history UI. Used unchanged by both the menu bar dropdown and the
/// floating panel — the only difference between them is the frame the caller
/// wraps it in, and what they do with an activated entry.
struct HistoryListView: View {
    let model: AppModel

    /// The caller decides what activation means: the panel copies and pastes,
    /// the menu bar dropdown only copies, because it has no record of which app
    /// to hand focus back to.
    var onActivate: (ClipboardItem) -> Void = { _ in }
    var onDismiss: () -> Void = {}
    var onOpenPreferences: () -> Void = {}
    /// The panel is wide enough for a preview pane; the menu bar dropdown is not.
    var showsPreview: Bool = false

    private static let listWidth: CGFloat = 340

    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var history = model.history

        VStack(spacing: 0) {
            if let startupError = model.startupError {
                errorState(startupError)
            } else {
                if model.showsAccessibilityBanner {
                    accessibilityBanner
                    Divider()
                }
                searchField(text: $history.searchText)
                Divider()
                filterBar
                Divider()
                HStack(spacing: 0) {
                    Group {
                        if history.items.isEmpty {
                            emptyState
                        } else {
                            list
                        }
                    }
                    .frame(maxWidth: showsPreview ? Self.listWidth : .infinity)

                    if showsPreview {
                        Divider()
                        ContentPreviewView(item: model.selectedItem,
                                           preview: model.preview)
                    }
                }
            }
            Divider()
            footer
        }
        .onAppear {
            searchFocused = true
            model.syncPreview()
        }
        .onChange(of: model.history.searchText) { model.resetSelection() }
        .onChange(of: model.selectedIndex) { model.syncPreview() }
        // Covers the list arriving or changing under a selection that has not
        // moved — a fresh copy, or the first load after launch.
        .onChange(of: model.history.items.first?.id) { model.syncPreview() }
        // Fallback only. In the panel, PanelController's key monitor sees
        // Escape first so it can clear the query before dismissing.
        .onExitCommand { onDismiss() }
    }

    // MARK: - Onboarding

    private var accessibilityBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "hand.raised")
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("Paste straight into apps")
                    .font(.callout.weight(.medium))
                Text(model.accessibility.hasRequested
                     ? "Waiting for access. Add PasteBar under Privacy & Security → Accessibility."
                     : "PasteBar needs Accessibility access to press Command-V for you. Without it, entries are copied to the clipboard only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            VStack(spacing: 4) {
                Button {
                    model.hasDismissedAccessibilityBanner = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Keep copy-only behaviour and stop showing this.")

                Button(model.accessibility.hasRequested ? "Settings" : "Enable") {
                    if model.accessibility.hasRequested {
                        model.accessibility.openSystemSettings()
                    } else {
                        model.accessibility.request()
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.10))
    }

    // MARK: - Filters

    /// Scope chips plus a source menu. Hidden in the menu bar dropdown, which
    /// is 340pt wide and has no room to spare.
    @ViewBuilder
    private var filterBar: some View {
        if showsPreview {
            HStack(spacing: 6) {
                kindChip(nil, label: "All", systemImage: "square.grid.2x2")
                kindChip(.text, label: "Text", systemImage: "textformat")
                kindChip(.image, label: "Images", systemImage: "photo")
                kindChip(.files, label: "Files", systemImage: "doc")

                Spacer(minLength: 0)

                sourceMenu
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    /// `.richText` rides along with `.text`: the distinction is about what is
    /// on the pasteboard, not about what the user thinks they copied.
    private func kindChip(_ kind: ClipboardKind?,
                          label: String,
                          systemImage: String) -> some View {
        let isSelected = model.history.kindFilter == kind
        return Button {
            model.history.kindFilter = kind
        } label: {
            Label(label, systemImage: systemImage)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(isSelected
                                   ? Color.accentColor.opacity(0.25)
                                   : Color.secondary.opacity(0.10))
                )
                .overlay(
                    Capsule().stroke(isSelected
                                     ? Color.accentColor.opacity(0.6)
                                     : .clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var sourceMenu: some View {
        Menu {
            Button("Any app") { model.history.sourceFilter = nil }
            if !model.history.sources.isEmpty {
                Divider()
                ForEach(model.history.sources, id: \.bundleIdentifier) { source in
                    Button(source.localizedName) {
                        model.history.sourceFilter = source.bundleIdentifier
                    }
                }
            }
        } label: {
            Label(selectedSourceName ?? "Any app", systemImage: "app.badge")
                .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var selectedSourceName: String? {
        guard let identifier = model.history.sourceFilter else { return nil }
        return model.history.sources
            .first { $0.bundleIdentifier == identifier }?
            .localizedName ?? identifier
    }

    // MARK: - Row menu

    @ViewBuilder
    private func menu(for item: ClipboardItem) -> some View {
        Button("Paste") { onActivate(item) }
        Button("Copy only") {
            model.copyToPasteboard(item)
            onDismiss()
        }

        let transforms = model.availableTransforms(for: item)
        if !transforms.isEmpty {
            Divider()
            ForEach(transforms) { transform in
                Button {
                    model.copyTransformed(item, using: transform)
                    onDismiss()
                } label: {
                    Label(transform.title, systemImage: transform.systemImage)
                }
            }
        }

        if model.recognisedText(for: item) != nil {
            Divider()
            Button {
                model.copyRecognisedText(item)
                onDismiss()
            } label: {
                Label("Copy Text from Image", systemImage: "text.viewfinder")
            }
        }

        let actions = SmartAction.detect(in: item.previewText)
        if !actions.isEmpty {
            Divider()
            ForEach(actions) { action in
                Button {
                    action.perform()
                    onDismiss()
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                }
            }
        }

        Divider()
        Button(item.isPinned ? "Unpin" : "Pin") {
            model.history.setPinned(!item.isPinned, for: item)
        }
        Button("Delete") { model.history.delete(item) }
    }

    // MARK: - Search

    private func searchField(text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search history", text: text)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searchFocused)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - List

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(model.history.items.enumerated()), id: \.element.id) {
                        index, item in
                        ClipboardRowView(
                            item: item,
                            isHighlighted: index == model.selectedIndex,
                            positionHint: index < 9 ? index + 1 : nil
                        )
                        .id(item.id)
                        // Hover moves the selection so the mouse and the arrow
                        // keys never disagree about what Return will paste.
                        .onHover { if $0 { model.selectedIndex = index } }
                        .onTapGesture { onActivate(item) }
                        .contextMenu { menu(for: item) }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.selectedIndex) {
                guard let item = model.selectedItem else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(item.id, anchor: .center)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - States

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: model.history.searchText.isEmpty
                  ? "doc.on.clipboard"
                  : "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.tertiary)
            Text(model.history.searchText.isEmpty ? "Nothing copied yet" : "No matches")
                .foregroundStyle(.secondary)
            if model.history.searchText.isEmpty {
                Text("Copy something and it will show up here.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 28)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .foregroundStyle(.orange)
            Text("History is unavailable")
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 24)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("\(model.history.items.count) items")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button("Clear") { model.history.deleteUnpinned() }
                .buttonStyle(.plain)
                .disabled(model.history.items.isEmpty)
                .help("Removes unpinned history. Pinned entries are kept.")

            Button("Settings") { onOpenPreferences() }
                .buttonStyle(.plain)

            #if DEBUG
            Button("Seed") { model.seedSampleData() }
                .buttonStyle(.plain)
                .help("Insert 10,000 rows to check search latency and retention.")
            #endif

            Button("Quit") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.plain)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
