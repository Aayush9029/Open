import Dependencies
import DependenciesMacros
import Foundation

@DependencyClient
public struct SettingsIndexClient: Sendable {
    public var scan: @Sendable () async -> [AppEntry] = { [] }
}

extension SettingsIndexClient: DependencyKey {
    public static var liveValue: Self {
        Self(scan: { await Task.detached(priority: .userInitiated) { SettingsIndexer.scan() }.value })
    }
}

extension SettingsIndexClient: TestDependencyKey {
    public static var testValue: Self { Self() }
}

public extension DependencyValues {
    var settingsIndexClient: SettingsIndexClient {
        get { self[SettingsIndexClient.self] }
        set { self[SettingsIndexClient.self] = newValue }
    }
}

/// Reads the panes System Settings loads, and the localized search terms Apple ships inside each
/// one. The section keys in those files are the anchors its URL scheme accepts.
enum SettingsIndexer {
    private static let root = URL(filePath: "/System/Library/ExtensionKit/Extensions")

    /// Panes that need specific hardware or enrollment, or that only System Settings can show.
    private static let excluded: Set<String> = [
        "com.apple.CD-DVD-Settings.extension",
        "com.apple.ClassKit-Settings.extension",
        "com.apple.Classroom-Settings.extension",
        "com.apple.FollowUpSettings.FollowUpSettingsExtension",
        "com.apple.HeadphoneSettings",
        "com.apple.Touch-Settings.extension",
    ]

    /// Panes whose bundle carries only an internal name.
    private static let names = ["com.apple.Battery-Settings.extension": "Battery & Energy"]

    /// Panes whose bundle carries only the generic extension icon.
    private static let icons = ["com.apple.Battery-Settings.extension": URL(string: "symbol:battery.100percent#green")!]

    /// Common searches that Apple's own terms miss.
    private static let extraKeywords = [
        "com.apple.Appearance-Settings.extension": "dark mode light mode theme",
        "com.apple.Battery-Settings.extension": "power sleep low power mode charging",
        "com.apple.ControlCenter-Settings.extension": "control center clock",
        "com.apple.Desktop-Settings.extension": "stage manager mission control hot corners widgets default browser",
        "com.apple.Focus-Settings.extension": "do not disturb dnd",
        "com.apple.Localization-Settings.extension": "translation temperature first day of week",
        "com.apple.Mouse-Settings.extension": "tracking speed natural scrolling pointer",
        "com.apple.Notifications-Settings.extension": "alerts banners badges",
        "com.apple.Software-Update-Settings.extension": "macos upgrade",
        "com.apple.Time-Machine-Settings.extension": "backup",
        "com.apple.Touch-ID-Settings.extension": "fingerprint login unlock",
        "com.apple.Trackpad-Settings.extension": "tracking speed natural scrolling gestures tap to click",
        "com.apple.Wallpaper-Settings.extension": "background screen saver",
        "com.apple.settings.Storage": "disk space",
        "com.apple.wifi-settings-extension": "wifi wireless internet",
    ]

    static func scan() -> [AppEntry] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "appex" }.sorted { $0.path < $1.path }.flatMap(entries)
    }

    private static func entries(for url: URL) -> [AppEntry] {
        guard let bundle = Bundle(url: url),
              let bundleID = bundle.bundleIdentifier, !excluded.contains(bundleID),
              let attributes = bundle.infoDictionary?["EXAppExtensionAttributes"] as? [String: Any],
              attributes["EXExtensionPointIdentifier"] as? String == "com.apple.Settings.extension.ui",
              let settings = attributes["SettingsExtensionAttributes"] as? [String: Any],
              settings["allowsXAppleSystemPreferencesURLScheme"] as? Bool == true,
              let name = names[bundleID]
                ?? bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String
                ?? bundle.infoDictionary?["CFBundleDisplayName"] as? String,
              let paneURL = URL(string: "x-apple.systempreferences:\(bundleID)")
        else { return [] }

        func entry(_ title: String, id: String, url link: URL, keywords: String, isPane: Bool) -> AppEntry {
            AppEntry(
                id: .init(rawValue: id), name: title, bundleID: id, url: link, version: nil,
                setting: .init(pane: name, isPane: isPane, keywords: keywords, iconURL: icons[bundleID] ?? url)
            )
        }

        var result = [entry(name, id: bundleID, url: paneURL, keywords: extraKeywords[bundleID] ?? "", isPane: true)]
        guard let file = settings["searchTermsFileName"] as? String,
              let terms = bundle.url(forResource: file, withExtension: "searchTerms"),
              let data = try? Data(contentsOf: terms),
              let sections = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return result }

        var seen: Set<String> = [name]
        for (anchor, section) in sections.sorted(by: { $0.key < $1.key }) {
            let strings = (section as? [String: Any])?["localizableStrings"] as? [[String: Any]] ?? []
            let query = anchor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            guard let link = URL(string: "\(paneURL.absoluteString)?\(query)") else { continue }
            for string in strings {
                guard let title = string["title"] as? String, !title.isEmpty, seen.insert(title).inserted else { continue }
                let keywords = string["index"] as? String ?? ""
                result.append(entry(title, id: "\(bundleID)?\(anchor)#\(title)", url: link, keywords: keywords, isPane: false))
            }
        }
        return result
    }
}
