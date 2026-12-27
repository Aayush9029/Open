import CoreGraphics
import CustomDump
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OpenKit

struct CommandToolTests {
    @Test func processesSortByCPUAndKeepSpacesInNames() {
        let entries = ProcessList.parse("""
          101   0.5  2048 /usr/libexec/quiet
          202  88.0 10240 /Applications/My App.app/Contents/MacOS/My App
          303   0.0     0 (zombie)
        """)
        expectNoDifference(entries.map(\.name), ["My App", "quiet"])
        #expect(entries.first?.iconURL.path == "/Applications/My App.app")
        #expect(entries.first?.item?.action == .quit(pid: 202))
        expectNoDifference(
            entries.first?.item?.process,
            ProcessUsage(path: "/Applications/My App.app/Contents/MacOS/My App", cpu: 88, kilobytes: 10240)
        )
    }

    @Test func petalHistoryPrefersSmartTextAndStaysInItsFolder() throws {
        let folder = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "transcripts"), withIntermediateDirectories: true)
        try Data("smart text".utf8).write(to: folder.appending(path: "transcripts/a.txt"))
        try Data("""
        [{"day": "d", "entries": [
          {"id": "old", "timestamp": 700000000, "transcript": "older"},
          {"id": "escape", "timestamp": "2026-12-26T21:42:00Z", "transcriptRelativePath": "../../../etc/hosts"},
          {"id": "new", "timestamp": "2026-12-25T21:42:00.500Z", "transcript": "raw", "variants": [
            {"mode": "original", "transcriptRelativePath": "transcripts/none.txt"},
            {"mode": "smart", "transcriptRelativePath": "transcripts/a.txt"}]}
        ]}]
        """.utf8).write(to: folder.appending(path: "history.json"))
        let history = PetalHistory(directory: folder)
        #expect(history.latest() == "smart text")
        expectNoDifference(history.entries().map(\.name), ["smart text", "older"])
    }

    @Test func imagesConvertWithoutReplacingFiles() throws {
        let folder = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = try #require(CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let file = folder.appending(path: "photo.png")
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        let original = try Data(contentsOf: file)

        #expect(ImageConverter.write(.convert(.png), file: file)?.lastPathComponent == "photo 2.png")
        #expect(try Data(contentsOf: file) == original)
        for (change, name, width, height) in [
            (ImageConverter.Change.convert(.jpeg), "photo.jpeg", 40, 20), (.convert(.heic), "photo.heic", 40, 20),
            (.scaleHalf, "photo 50%.png", 20, 10), (.rotate, "photo rotated.png", 20, 40),
        ] {
            let url = try #require(ImageConverter.write(change, file: file))
            #expect(url.lastPathComponent == name)
            let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            #expect(image.width == width && image.height == height)
        }
    }

    @Test(arguments: [("1.1.1.1", true), ("2606:4700::1111", true), ("apple.com", true), ("1.1.1", false), ("toronto", false), ("v1.", false)])
    func hostsAreToldFromFilterText(text: String, isHost: Bool) {
        #expect(NetworkLookup.isHost(text) == isHost)
    }

    @Test func portsBelongToTheirProcess() {
        let paths: [Int32: String] = [10: "/opt/homebrew/bin/node", 20: "/Applications/My App.app/Contents/MacOS/My App"]
        let entries = PortList.parse("p10\nn*:8080\nn[::1]:3000\nn127.0.0.1:3000\np20\nn*:443\np30\nn*:1", path: { paths[$0] })
        expectNoDifference(entries.map(\.name), [":443", ":3000", ":8080"])
        expectNoDifference(entries.map(\.item?.processName), ["My App", "node", "node"])
        #expect(entries[1].item?.action == .quit(pid: 10))
    }

    @Test func moleListKeepsItsOwnNamesAndQuotesThem() {
        let entries = Mole.parse("""
        [{"name": "Slack", "bundle_id": "a", "source": "Homebrew", "uninstall_name": "slack", "path": "/Applications/Slack.app", "size": "286.2MB"},
         {"name": "Bob's", "bundle_id": "b", "source": "App", "uninstall_name": "Bob's; reboot", "path": "/Applications/Bob's.app", "size": "--"}]
        """)
        expectNoDifference(entries.map(\.name), ["Bob's", "Slack"])
        expectNoDifference(entries.map(\.detail), [nil, "286.2MB"])
        #expect(entries.last?.item?.action == .uninstall(name: "slack"))
        #expect(Mole.script(tool: "/bin/mo", name: "Bob's; reboot").contains("'/bin/mo' uninstall -- 'Bob'\\''s; reboot'"))
    }

    @Test func onlyExistingFoldersAreListed() throws {
        let home = URL.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appending(path: "Downloads"), withIntermediateDirectories: true)
        try Data().write(to: home.appending(path: "Developer"))
        let folders = FolderIndexer.folders(home: home)
        expectNoDifference(folders.map(\.name), ["Downloads", "Applications", "Home Folder"])
        #expect(folders.allSatisfy { $0.isFolder && $0.isApp && $0.primaryAction == .open })
    }

    @Test func liveIndexHasFinder() async {
        let apps = await AppIndexClient.liveValue.scan(includeSystemApps: false)
        #expect(apps[id: "com.apple.finder"]?.name == "Finder")
    }
}
