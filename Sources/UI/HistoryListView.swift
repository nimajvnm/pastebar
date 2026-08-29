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
                        .contextMenu {
                            Button("Paste") { onActivate(item) }
                            Button("Copy only") {
                                model.copyToPasteboard(item)
                                onDismiss()
                            }
                            Divider()
                            Button(item.isPinned ? "Unpin" : "Pin") {
                                model.history.setPinned(!item.isPinned, for: item)
                            }
                            Button("Delete") { model.history.delete(item) }
                        }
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
