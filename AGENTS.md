# Open

Open is a macOS app launcher: a hot key shows a Liquid Glass panel that fuzzy-matches installed apps, ranks them by frecency, and supports aliases and an actions panel. It also searches System Settings, menu items and built-in commands (screenshots, dark mode, emoji, clipboard history). Status: in active development (0.1.0), installed on Mini. Repository `Aayush9029/Open`, MIT license. There is no DMG on purpose: people build it from source.

Stack: Swift, SwiftUI and AppKit, Tuist, Point-Free libraries (Dependencies, Sharing, IdentifiedCollections, Tagged, IssueReporting), KeyboardShortcuts.

## Commands

| Task | Command |
|------|---------|
| Resolve packages | `tuist install` |
| Generate the workspace | `tuist generate --no-open` |
| Build | `xcodebuild build -workspace Open.xcworkspace -scheme Open -destination 'platform=macOS'` |
| Benchmark | Build scheme `OpenBench` with `-configuration Release`, then run it with `--panel` (UI only), `--snapshot <dir>` (pictures) `--query <text>…` (top results), `--clipboard` (search over 5,000 clips), `--clipboard-store`, `--emoji`, `--memory` or `--menus` (menu scanner on its own menus; needs Accessibility access) |
| Test | `xcodebuild test -workspace Open.xcworkspace -scheme OpenKit -destination 'platform=macOS'` |

## Architecture

| Unit | Role |
|------|------|
| `Open/` | App target: `OpenApp`, `AppDelegate`, `AppIcon.icon` |
| `OpenKit/Sources` | `LauncherModel`, hot key, shared keys, clients (`AppIndexClient`, `AppLauncherClient`, `LoginItemClient`, `WindowClient`), `FuzzyMatcher`, `Frecency` |
| `OpenUI/Sources` | Panel, search header, results list, actions surface, settings |
| `OpenBench/` | Performance benchmark: compare its instruction counts, because times change with machine load |
| `OpenKitTests/` | Frecency, fuzzy matcher, search index, and launcher model tests |

## Rules

- Keep logic in `OpenKit` behind dependency clients. Views in `OpenUI` call the model only.
- `*.xcodeproj` and `*.xcworkspace` are generated and ignored. Edit `Project.swift` and `Tuist/Package.swift`.
- Do not commit release builds. Keep notarized output such as `build-release/` out of git.
- The search field and results list are AppKit views that update directly from the model (`LauncherModel.addObserver`). The list recycles a fixed pool of rows and draws cached text images, so it has no `NSTableView`. After a change there, test real typing, undo, paste, input methods and scrolling, because the unit tests cannot see them. Keep typing and arrow keys out of the SwiftUI graph, and do not read `searchText` or `selection` in `PanelContentView.body`.
- System Settings results come from the `searchTerms` files inside Apple's Settings extensions (`SettingsIndexClient`). Add a missing keyword to `extraKeywords`. Keep word-start matching for settings, because fuzzy matches would bury apps.
- Take panel spacing from `PanelMetrics`. Its heights make the list end on a whole row above the bottom buttons, so check `OpenBench --snapshot` pictures (`--light` for light mode) after a change.
- Views that need the kind of the selection read `primaryAction`, which changes much less often than `selection`.
- Menu bar search (`MenuItemClient`) needs Accessibility access and reads the app that owns the menu bar each time the panel opens. An empty query shows only apps.
- Built-in commands are cases of `Command`, run by `CommandClient`. A command with a `scope` opens a list inside the panel (`SnippetClient`) instead of closing it.
- Clipboard history (`ClipboardStore`) keeps text for 7 days in a private SQLite file and skips content marked as concealed. Never write copied text to logs, `launchStats` or any other file. The list loads short previews and is searched in memory; the full text is read on paste.
- Toggle Desktop Icons must relaunch Finder with `terminate()`, because Finder reads the setting only at launch. Do not kill it, since it can be copying files.
- Commands belong to a `CommandGroup` that Settings turns on or off as a whole. A group with a `requiredApp` shows only where that app is installed.
- Never use `NSAlert` for confirmation: the system gives alerts of a background app no keyboard focus. Ask in the panel with `needsConfirmation`.
- The README pictures are real screenshots in `.github/`. `numbers.svg` holds measured values; change them only after a new measurement.
- Check the clipboard every half second and no slower: of two texts copied within one interval, only the second is seen.
- Icons of commands are set in `Command.info`: `symbol:<SF Symbol>#<color>` draws a tile (`IconTile`), and `asset:<name>` uses a picture in `OpenUI/Resources/Icons`. Those pictures come from Raycast's MIT-licensed extensions, so keep their license file there. Do not show gray tiles, a source icon that repeats the main icon, or an icon in front of copied text.
- `openapp://confetti` is the only link that Open accepts, because any website can open one. Never add a link that changes something.
- Uninstall App only starts Mole (`mo uninstall`) in a terminal, because Mole shows what it removes and asks first. Do not write uninstall logic here.
- Finder and the usual folders are added to the app index by hand (`AppIndexClient`, `FolderIndexer`), because Finder is not in a scanned folder. Folders count as apps in search, usage and hiding.
- Settings and menu items name their kind in a tertiary color before the source icon (`AppEntry.note`). Commands and apps do not, because their icon says enough.
