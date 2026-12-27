import AppKit

/// Uninstalls apps with the Mole command line tool (https://mole.fit), which also finds their leftovers.
enum Mole {
    static let tool = ["/opt/homebrew/bin/mo", "/usr/local/bin/mo"].first { FileManager.default.isExecutableFile(atPath: $0) }

    private struct App: Decodable {
        let name: String
        let uninstallName: String
        let path: String
        let size: String
    }

    static func apps() async -> [AppEntry] {
        guard let tool, let output = await Subprocess.output(tool, ["uninstall", "--list"]) else { return [] }
        return parse(output)
    }

    static func parse(_ output: String) -> [AppEntry] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let apps = (try? decoder.decode([App].self, from: Data(output.utf8))) ?? []
        return apps
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { app in
                .item(id: "uninstall:\(app.path)", name: app.name, ScopeItem(
                    action: .uninstall(name: app.uninstallName), iconURL: URL(filePath: app.path),
                    detail: app.size.first?.isNumber == true ? app.size : nil
                ))
            }
    }

    /// Opens Mole in a terminal, where it lists what it will remove and asks before it does.
    @MainActor
    static func uninstall(_ name: String) {
        guard let tool else { return }
        let file = URL.temporaryDirectory.appending(component: "uninstall-\(UUID().uuidString).command")
        let created = FileManager.default.createFile(
            atPath: file.path, contents: Data(script(tool: tool, name: name).utf8), attributes: [.posixPermissions: 0o700]
        )
        guard created else { return }
        guard let ghostty = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.mitchellh.ghostty") else {
            NSWorkspace.shared.open(file)
            return
        }
        // Opening the file with Ghostty would make it ask for permission to run the script.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--quit-after-last-window-closed=true", "--window-save-state=never", "-e", file.path]
        NSWorkspace.shared.openApplication(at: ghostty, configuration: configuration, completionHandler: nil)
    }

    static func script(tool: String, name: String) -> String {
        """
        #!/bin/zsh -l
        rm -f -- "$0"
        clear
        \(quoted(tool)) uninstall -- \(quoted(name))

        """
    }

    private static func quoted(_ text: String) -> String { "'" + text.replacing("'", with: "'\\''") + "'" }
}
