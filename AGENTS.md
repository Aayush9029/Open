# Open

Open is a macOS app launcher: a hot key shows a Liquid Glass panel that fuzzy-matches installed apps, ranks them by frecency, and supports aliases and an actions panel. Status: prototype (0.1.0), paused since July 2026. Private repository `Aayush9029/Open`.

Stack: Swift, SwiftUI and AppKit, Tuist, Point-Free libraries (Dependencies, Sharing, Tagged, SwiftNavigation, CasePaths), KeyboardShortcuts.

## Commands

| Task | Command |
|------|---------|
| Resolve packages | `tuist install` |
| Generate the workspace | `tuist generate --no-open` |
| Build | `xcodebuild build -workspace Open.xcworkspace -scheme Open -destination 'platform=macOS'` |
| Test | `xcodebuild test -workspace Open.xcworkspace -scheme OpenKit -destination 'platform=macOS'` |

## Architecture

| Unit | Role |
|------|------|
| `Open/` | App target: `OpenApp`, `AppDelegate`, `AppIcon.icon` |
| `OpenKit/Sources` | `LauncherModel`, hot key, shared keys, clients (`AppIndexClient`, `AppLauncherClient`, `LoginItemClient`, `WindowClient`), `FuzzyMatcher`, `Frecency` |
| `OpenUI/Sources` | Panel, search header, results list, actions surface, settings |
| `OpenKitTests/` | Frecency, fuzzy matcher, and launcher model tests |

## Rules

- Keep logic in `OpenKit` behind dependency clients. Views in `OpenUI` call the model only.
- `*.xcodeproj` and `*.xcworkspace` are generated and ignored. Edit `Project.swift` and `Tuist/Package.swift`.
- Do not commit release builds. Keep notarized output such as `build-release/` out of git.
