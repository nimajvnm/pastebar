<div align="center">

<img src="docs/icon.png" width="128" alt="PasteBar icon">

# PasteBar

**A fast, private clipboard manager for macOS.**

Everything you copy, one hotkey away — including the text inside your screenshots.

[**Download PasteBar 0.1.0**](https://github.com/nimajvnm/pastebar/releases/latest/download/PasteBar-0.1.0.dmg)
&nbsp;·&nbsp;
[Release notes](https://github.com/nimajvnm/pastebar/releases/latest)

<img src="docs/panel.png" width="760" alt="The PasteBar history panel">

</div>

---

## What it does

PasteBar watches the system clipboard, keeps a searchable history, and pastes
any entry straight back into whatever app you were using. It stays out of the
way: no Dock bouncing, no window to manage, no account, no network.

### Features

- **Full history** — text, rich text, images, and file copies, with the app each
  came from and how many times you've copied it.
- **Searchable screenshots** — copied images are run through on-device text
  recognition, so a screenshot of an invoice is findable by typing `invoice`.
- **Instant search** — SQLite FTS5 with prefix matching; results narrow as you
  type, across tens of thousands of entries.
- **Paste-back** — choose an entry and it lands in the app you came from, no
  manual ⌘V.
- **Paste as plain text** — Shift-Return strips formatting. Plus Trim
  Whitespace, UPPERCASE, lowercase, and Format JSON.
- **Smart actions** — copied a URL, an email address, or a colour? Open it,
  compose to it, or convert between `#RRGGBB` and `rgb(r, g, b)`.
- **Filters** — narrow to Text / Images / Files, or to a single source app.
- **Pinning** — keep entries at the top, exempt from cleanup.
- **Private by default** — password manager copies are never recorded, and you
  can exclude any app entirely.
- **Yours alone** — everything is a local SQLite file. Nothing is uploaded.

---

## Requirements

macOS 14 (Sonoma) or later. Apple silicon.

## Install

### From the DMG

1. Download the latest
   [`PasteBar-0.1.0.dmg`](https://github.com/nimajvnm/pastebar/releases/latest/download/PasteBar-0.1.0.dmg),
   open it, and drag **PasteBar** to **Applications**.
2. The build is signed ad-hoc rather than with a paid Apple Developer ID, so
   Gatekeeper will not open it on a double-click. **Right-click the app →
   Open**, then confirm. You only do this once.

   If macOS still refuses, clear the quarantine flag:

   ```bash
   xattr -dr com.apple.quarantine /Applications/PasteBar.app
   ```

3. Launch it. PasteBar has no window — press **⌘⇧V** to summon the history
   panel.

### Grant Accessibility access

Paste-back works by pressing ⌘V in the target app for you, and macOS requires
explicit permission for that. Without it PasteBar still copies to the clipboard;
it just can't press the keys.

1. Press **⌘⇧V** and choose any entry — an alert offers **Open System Settings**.
2. Add **PasteBar** under Privacy & Security → Accessibility and switch it on.

> **If the switch already looks on but pasting does nothing**, the entry is
> stale. macOS ties this permission to the exact app binary, so it silently
> stops applying after the app is rebuilt or replaced — while the switch keeps
> showing as enabled. Select PasteBar, remove it with the **−** button, then add
> it again. Toggling it off and on is not enough.

---

## Using it

| Shortcut | Action |
| --- | --- |
| `⌘⇧V` | Show / hide the history panel |
| `↑` `↓` | Move through entries |
| `Return` | Paste the selected entry |
| `⇧Return` | Paste as plain text, without formatting |
| `⌥Return` | Copy to the clipboard without pasting |
| `⌘1` … `⌘9` | Paste by position (add `⇧` for plain text) |
| `Esc` | Clear the search, then close the panel |

Type to search the moment the panel opens. Right-click any entry for transforms,
smart actions, pin, and delete.

## Settings

Open **Settings** from the panel footer.

- **General** — change the hotkey, toggle automatic paste, show or hide the Dock
  and menu bar icons, launch at login, and check Accessibility status.
- **Privacy** — exclude specific apps from ever being recorded.
- **History** — retention limits: **10,000 entries**, **30 days**, and **512 MB**
  by default. Set any to `0` for unlimited. Pinned entries are never pruned.

PasteBar ships with the Dock icon on and the menu bar icon off; both are
toggles, and with both off it lives entirely behind the hotkey. Quit is always
in the panel footer.

## Privacy

Anything marked with the [nspasteboard.org](http://nspasteboard.org) concealed,
transient, or auto-generated types is **never** written to disk — that is how
password managers say "don't save this". This is not a preference you can switch
off, because an option to record password copies is not one anyone should be
able to enable by accident.

Your history lives here, and nowhere else:

```
~/Library/Application Support/PasteBar/
  history.sqlite     entries, representations, FTS5 index
  Blobs/xx/<sha256>  payloads over 32 KB
```

Delete that directory to reset completely.

---

## Build from source

The Xcode project is generated from `project.yml` so it stays diffable and never
lands in a commit.

```bash
brew install xcodegen
xcodegen generate
open PasteBar.xcodeproj
```

Or build and package a DMG from the command line:

```bash
xcodegen generate
xcodebuild -project PasteBar.xcodeproj -scheme PasteBar -configuration Release \
  -derivedDataPath ./build CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual build
```

Dependencies are resolved by SwiftPM: [GRDB](https://github.com/groue/GRDB.swift)
for storage and [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)
for the global hotkey.

> **Do not enable App Sandbox.** Paste-back synthesises ⌘V into the frontmost
> app through Accessibility, which the sandbox does not accommodate.

> `DEBUG` builds set `eraseDatabaseOnSchemaChange`, so schema edits wipe local
> history. Build Release if you care about the contents.

### Regenerating the app icon

`Sources/Assets.xcassets/AppIcon.appiconset` is rendered from
`Sources/assets/logo/pastebar.png`. The artwork is full-bleed on purpose: macOS
26 composites app icons onto its own rounded container, so artwork with built-in
margins gets inset twice and floats on a white tile.

## Project layout

```
Sources/
  PasteBarApp.swift        @main, MenuBarExtra scene
  App/AppModel.swift       wires capture -> store -> history, runs retention
  Core/                    ClipboardContent, ClipboardItem, SourceApp, History,
                           ContentTransform, SmartAction
  Capture/                 Monitor, PasteboardReader, PrivacyFilter, Writer,
                           TextRecognizer (Vision OCR)
  Storage/                 AppDatabase, Records, ClipboardStore, BlobStore
  UI/                      HistoryListView, ClipboardRowView
  UI/Panel/                HistoryPanel, PanelController
  UI/Preview/              ContentPreview, ContentPreviewView, ThumbnailCache
  Paste/                   Paster, KeyboardLayout
  Permissions/             AccessibilityPermission
  Preferences/             Preferences, LoginItem, PreferencesView + window
```

## Troubleshooting

**Choosing an entry copies it but doesn't paste.** Accessibility access is
missing or stale — see the note under [Install](#grant-accessibility-access).

To see exactly what happened, reproduce it and then run:

```bash
log show --last 5m --info --debug --predicate 'subsystem == "com.pastebar.PasteBar"'
```

- `posted Command-V to <app>` — PasteBar did its part; the target app ignored it.
- `did not come forward in time` — the target app refused to activate.
- `copy-only: trusted=false` — Accessibility is not actually granted.

**The panel opens but typing does nothing.** Another app is holding keyboard
focus. Dismiss with `Esc` and try again.

## Roadmap

- [x] **Phase 0** — Menu bar only app, no Dock icon
- [x] **Phase 1** — Capture: `changeCount` polling, dedupe, source attribution
- [x] **Phase 2** — Persistence: GRDB + FTS5, blob store, retention, search
- [x] **Phase 3** — Floating panel, global hotkey, keyboard navigation
- [x] **Phase 4** — Paste-back via synthetic ⌘V, Accessibility onboarding
- [x] **Phase 5** — Privacy preferences, app exclusions, launch at login
- [x] **Phase 6** — Rich types: images, files, RTF/HTML, preview pane
- [x] **Phase 7** — OCR search, transforms, filters, smart actions
- [ ] Developer ID signing and notarisation
- [ ] Snippets and templates
