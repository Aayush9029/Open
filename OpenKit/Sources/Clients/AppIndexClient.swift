import Dependencies
import DependenciesMacros
import Foundation
import IdentifiedCollections

@DependencyClient
public struct AppIndexClient: Sendable {
    public var scan: @Sendable (_ includeSystemApps: Bool) async -> IdentifiedArrayOf<AppEntry> = { _ in [] }
    public var isInstalled: @Sendable (_ url: URL) -> Bool = { _ in false }
}

extension AppIndexClient: DependencyKey {
    public static var liveValue: Self {
        Self(
            scan: { includeSystemApps in
                await AppIndexer.shared.scan(includeSystemApps: includeSystemApps)
            },
            isInstalled: { FileManager.default.fileExists(atPath: $0.path) }
        )
    }
}

extension AppIndexClient: TestDependencyKey {
    public static var testValue: Self { Self() }
}

public extension DependencyValues {
    var appIndexClient: AppIndexClient {
        get { self[AppIndexClient.self] }
        set { self[AppIndexClient.self] = newValue }
    }
}

private actor AppIndexer {
    static let shared = AppIndexer()

    func scan(includeSystemApps: Bool) -> IdentifiedArrayOf<AppEntry> {
        let fileManager = FileManager.default
        var roots: [URL] = [
            URL(filePath: "/Applications"),
            // Safari is exposed as a hidden symlink in /Applications on current macOS releases.
            // Scanning its real cryptex location keeps it launchable without indexing all hidden files.
            URL(filePath: "/System/Cryptexes/App/System/Applications"),
        ]
        if includeSystemApps {
            roots.append(URL(filePath: "/System/Applications"))
            roots.append(URL(filePath: "/System/Applications/Utilities"))
        }
        roots.append(fileManager.homeDirectoryForCurrentUser.appending(path: "Applications"))

        var entries: IdentifiedArrayOf<AppEntry> = []
        for root in roots {
            for url in applicationURLs(under: root, fileManager: fileManager) {
                guard let entry = makeEntry(url: url, fileManager: fileManager) else { continue }
                if entries[id: entry.id] == nil {
                    entries.append(entry)
                }
            }
        }
        // Finder sits among system services that aren't apps to open, so it is added by itself.
        if let finder = makeEntry(url: AppEntry.finderURL, fileManager: fileManager) { entries.append(finder) }
        entries.append(contentsOf: FolderIndexer.folders(home: fileManager.homeDirectoryForCurrentUser))
        entries.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return entries
    }

    private func applicationURLs(under root: URL, fileManager: FileManager) -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var urls: [URL] = []
        for case let url as URL in enumerator {
            if url.pathExtension == "app" {
                urls.append(url)
            } else if enumerator.level >= 3 {
                enumerator.skipDescendants()
            }
        }
        return urls
    }

    private func makeEntry(url: URL, fileManager: FileManager) -> AppEntry? {
        guard let bundle = Bundle(url: url) else { return nil }
        let rawName = fileManager.displayName(atPath: url.path)
        let name = rawName.hasSuffix(".app") ? String(rawName.dropLast(4)) : rawName
        let bundleID = bundle.bundleIdentifier
        let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String
        let identifier = AppEntry.ID(rawValue: bundleID ?? url.path)
        return AppEntry(id: identifier, name: name, bundleID: bundleID, url: url, version: version)
    }
}

enum FolderIndexer {
    /// The usual folders that exist on this Mac. Their icons come from the system.
    static func folders(home: URL) -> [AppEntry] {
        let folders = ["Desktop", "Documents", "Downloads", "Developer"].map { home.appending(path: $0, directoryHint: .isDirectory) }
            + [URL(filePath: "/Applications", directoryHint: .isDirectory), home]
        return folders.compactMap { url in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
            let id = AppEntry.folderPrefix + url.path
            return AppEntry(
                id: .init(rawValue: id), name: url == home ? "Home Folder" : FileManager.default.displayName(atPath: url.path),
                bundleID: id, url: url, version: nil
            )
        }
    }
}
