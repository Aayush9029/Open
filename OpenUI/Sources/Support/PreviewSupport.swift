#if DEBUG
import OpenKit
import SwiftUI

extension AppEntry {
    static let previewSamples: [AppEntry] = [
        AppEntry(id: "com.apple.Safari", name: "Safari", bundleID: "com.apple.Safari", url: URL(filePath: "/Applications/Safari.app"), version: "18.0"),
        AppEntry(id: "com.apple.dt.Xcode", name: "Xcode", bundleID: "com.apple.dt.Xcode", url: URL(filePath: "/Applications/Xcode.app"), version: "27.0"),
        AppEntry(id: "com.apple.Music", name: "Music", bundleID: "com.apple.Music", url: URL(filePath: "/System/Applications/Music.app"), version: "1.5"),
        AppEntry(id: "com.apple.Notes", name: "Notes", bundleID: "com.apple.Notes", url: URL(filePath: "/System/Applications/Notes.app"), version: "4.11"),
        AppEntry(id: "com.dr.safari", name: "Dark Reader for Safari", bundleID: "com.dr.safari", url: URL(filePath: "/Applications/Dark Reader for Safari.app"), version: "2.0"),
    ]
}

@MainActor
extension LauncherModel {
    static func preview(searchText: String = "") -> LauncherModel {
        let model = LauncherModel()
        model.$appIndex.withLock { $0 = IdentifiedArray(uniqueElements: AppEntry.previewSamples) }
        model.$launchStats.withLock {
            $0 = ["com.apple.Safari": LaunchStat(launchCount: 8, lastLaunchedAt: .now)]
        }
        model.searchText = searchText
        model.selection = model.filteredApps.first
        return model
    }
}
#endif
