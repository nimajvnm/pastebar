# PasteBar

A native macOS clipboard manager. Menu bar only, unsandboxed, macOS 14+.

## Build

The Xcode project is generated from `project.yml` so it stays diffable.

```
brew install xcodegen
xcodegen generate
open PasteBar.xcodeproj
```

If you would rather not install XcodeGen, create a macOS App target in Xcode by
hand, add `Sources/`, set `LSUIElement` to `YES`, and add the GRDB package
dependency. Nothing in `Sources/` depends on the generator.

Do **not** enable App Sandbox. Phase 4 uses Accessibility to synthesise
Command-V into the frontmost app, which the sandbox does not accommodate.

## Where data lives

```
~/Library/Application Support/PasteBar/
  history.sqlite     items, representations, FTS5 index
  Blobs/xx/<sha256>  representation payloads over 32 KB
```

Delete that directory to reset. In `DEBUG` builds the migrator is set to
`eraseDatabaseOnSchemaChange`, so schema edits wipe local history — remove that
before shipping.

## Roadmap

- [x] **Phase 0** — Skeleton: menu bar only app, no Dock icon
- [x] **Phase 1** — Capture: `changeCount` polling, dedupe, source attribution
- [x] **Phase 2** — Persistence: GRDB + FTS5, blob store, retention, search
- [x] **Phase 3** — Floating panel, global hotkey, keyboard navigation
- [x] **Phase 4** — Paste-back via synthetic Command-V, Accessibility onboarding
- [x] **Phase 5** — Privacy preferences, app exclusions, launch at login
- [x] **Phase 6** — Rich types: images, files, RTF/HTML, preview pane

## Layout

```
Sources/
  PasteBarApp.swift        @main, MenuBarExtra scene
  App/AppModel.swift       wires capture -> store -> history, runs retention
  Core/                    ClipboardContent, ClipboardItem, SourceApp, History
  Capture/                 Monitor, PasteboardReader, PrivacyFilter, Writer
  Storage/                 AppDatabase, Records, ClipboardStore, BlobStore
  UI/                      HistoryListView, ClipboardRowView
  UI/Panel/                HistoryPanel, PanelController
  UI/Preview/              ContentPreview, ContentPreviewView, ThumbnailCache
  Paste/                   Paster, KeyboardLayout
  Permissions/             AccessibilityPermission
  Preferences/             Preferences, LoginItem, PreferencesView + window
```

## Settings

Opened from the Settings button in either surface.

- **General** - hotkey recorder, automatic paste toggle, Accessibility status,
  launch at login
- **Privacy** - per-app exclusion list
- **History** - retention caps (0 means unlimited), clear unpinned

## Keyboard

Default hotkey is Command-Shift-V. It is bound through `KeyboardShortcuts`,
which wraps Carbon `RegisterEventHotKey` and needs no permission; a recorder UI
for rebinding it arrives with preferences in Phase 5.

| Key | Action |
| --- | --- |
| Up / Down | Move selection |
| Return | Paste selected entry |
| Command-1 .. 9 | Paste entry by position |
| Option-Return | Copy without pasting |
| Escape | Clear the query, or dismiss when it is already empty |

Pasting into other applications needs Accessibility access. Without it the app
degrades to copy-only and shows a dismissible banner; nothing else changes.

## Design notes

**Thumbnails live in the row, payloads do not.** An image entry stores a 64px
PNG on `clipboardItem` (schema v2) generated once at capture through ImageIO,
which reads only as much of the source as the thumbnail needs. Rows therefore
never touch the blob store to draw themselves: 500 visible rows cost a couple of
megabytes, not a couple of hundred.

**Preview loads are debounced and cancellable.** Holding the down arrow through
a hundred entries reads exactly one of them off disk.

**Rows carry no payload.** `ClipboardItem` is metadata only; the bytes live in
`ClipboardContent`, loaded by `ClipboardStore.content(for:)` at paste time. A
list of ten thousand entries must not mean ten thousand blobs in memory.

**Small blobs stay in SQLite.** Under 32 KB, inline in the row — SQLite beats
the filesystem at that size, and thousands of 200-byte files is a poor use of a
volume. Above it, content-addressed files under `Blobs/`, so identical payloads
share storage and orphans are collectable.

**Search is external-content FTS5.** The index stores no second copy of the
text; triggers installed by `synchronize(withTable:)` keep it in step. Queries
use `FTS5Pattern(matchingAllPrefixesIn:)` so partial words match as you type.

**Reads go through `ValueObservation`.** Pruning, deletes and pins reach the UI
without anyone remembering to refresh.

**The panel activates the app, then puts focus back.** A background app cannot
receive keystrokes, so `.nonactivatingPanel` alone would leave the search field
inert. `PanelController` records the frontmost app before activating and
reactivates it on dismiss - which is also what makes the Phase 4 synthetic
Command-V land in the right window.

**Command-V is resolved through the current keyboard layout.** Hardcoding key
code 9 is the usual shortcut and it is wrong on Dvorak and friends, where that
key produces some other character. `KeyboardLayout` reverse-maps V through
`UCKeyTranslate` and caches the result per input source.

**The paste waits for two things, not a fixed delay.** That the target app has
actually come forward, and that the user has released the hotkey modifiers -
Shift still held turns Command-V into Paste and Match Style.

**A failed `CGEvent.post` is silent.** No error, no exception, the keystroke
simply never arrives. That is why `AccessibilityPermission` is consulted before
pasting rather than after.

**Arrow keys are intercepted by a local event monitor**, not by SwiftUI key
handling, because the focused search field treats Up and Down as text
navigation and would swallow them first.

**Retention is read fresh at prune time**, through a `@Sendable` closure rather
than a value captured at launch, so changing a limit applies without a restart.
It reads `UserDefaults` directly because pruning runs off the main actor.

**Type-based privacy rules are not configurable.** Per-app exclusions are a
setting; ignoring content that password managers mark confidential is not. An
option to record those is not something anyone should be able to switch on.

**Settings temporarily makes the app `.regular`.** An `LSUIElement` app has no
menu bar, so without this there is no Edit menu and Command-A does not work in
the text fields. Closing the window returns it to `.accessory`.

**Pins are exempt from every retention rule** — count, age and bytes. `Clear`
deletes unpinned entries only.
