import AppKit
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct PreferencesView: View {
    let model: AppModel

    var body: some View {
        TabView {
            GeneralTab(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
            PrivacyTab(model: model)
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
            HistoryTab(model: model)
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
        }
        .frame(width: 480, height: 380)
    }
}

// MARK: - General

private struct GeneralTab: View {
    let model: AppModel

    var body: some View {
        @Bindable var preferences = model.preferences

        Form {
            Section {
                KeyboardShortcuts.Recorder("Show history:", name: .togglePanel)
            }

            Section {
                Toggle("Show icon in the Dock", isOn: $preferences.showsDockIcon)
                Toggle("Show icon in the menu bar",
                       isOn: $preferences.showsMenuBarIcon)
                Text("With this off, PasteBar is reachable only by its hotkey. Quit stays available in the panel's footer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Paste automatically after choosing an entry",
                       isOn: $preferences.pastesAutomatically)
                Text("When off, entries are only copied to the clipboard. Option-Return does this for a single entry either way.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Accessibility") {
                LabeledContent("Status") {
                    if model.accessibility.isTrusted {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        HStack {
                            Label("Not granted", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                            Button("Enable") { model.accessibility.request() }
                        }
                    }
                }
                Text("Required to press Command-V in other applications. Without it PasteBar can still copy to the clipboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.loginItem.isEnabled },
                    set: { model.loginItem.setEnabled($0) }
                ))
                if let failure = model.loginItem.failure {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.loginItem.refresh() }
    }
}

// MARK: - Privacy

private struct PrivacyTab: View {
    let model: AppModel

    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Never record copies from these apps")
                .font(.headline)

            List(selection: $selection) {
                ForEach(model.preferences.excludedBundleIdentifiers, id: \.self) { identifier in
                    HStack(spacing: 6) {
                        if let icon = SourceAppIconCache.shared.icon(for: identifier) {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 16, height: 16)
                        }
                        Text(displayName(for: identifier))
                        Spacer()
                        Text(identifier)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .tag(identifier)
                }
            }
            .border(Color.secondary.opacity(0.2))

            HStack {
                Button {
                    addApplications()
                } label: {
                    Image(systemName: "plus")
                }
                Button {
                    if let selection {
                        model.preferences.include(selection)
                        self.selection = nil
                    }
                } label: {
                    Image(systemName: "minus")
                }
                .disabled(selection == nil)
                Spacer()
            }

            Divider()

            Label {
                Text("Copies marked confidential by password managers are always ignored, and this cannot be switched off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    private func displayName(for bundleIdentifier: String) -> String {
        guard let url = NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: bundleIdentifier)
        else { return bundleIdentifier }
        return FileManager.default.displayName(atPath: url.path)
    }

    private func addApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Exclude"

        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let identifier = Bundle(url: url)?.bundleIdentifier else { continue }
            model.preferences.exclude(identifier)
        }
    }
}

// MARK: - History

private struct HistoryTab: View {
    let model: AppModel

    var body: some View {
        @Bindable var preferences = model.preferences

        Form {
            Section {
                LabeledContent("Keep at most") {
                    HStack {
                        TextField("", value: $preferences.maxItems, format: .number)
                            .frame(width: 80)
                        Text("entries")
                    }
                }
                LabeledContent("Discard after") {
                    HStack {
                        TextField("", value: $preferences.maxAgeDays, format: .number)
                            .frame(width: 80)
                        Text("days")
                    }
                }
                LabeledContent("Use at most") {
                    HStack {
                        TextField("", value: $preferences.maxTotalMegabytes, format: .number)
                            .frame(width: 80)
                        Text("MB")
                    }
                }
                Text("Zero means no limit. Pinned entries are exempt from all three.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Retention")
            }

            Section {
                Button("Clear unpinned history", role: .destructive) {
                    model.history.deleteUnpinned()
                }
                Text("\(model.history.items.count) entries currently listed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
