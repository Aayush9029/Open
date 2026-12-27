import Foundation

/// The TCP ports on which this user's processes wait for connections.
enum PortList {
    static func scan() async -> [AppEntry] {
        let arguments = ["-nP", "-a", "-u", String(getuid()), "-iTCP", "-sTCP:LISTEN", "-Fpn"]
        guard let output = await Subprocess.output("/usr/sbin/lsof", arguments) else { return [] }
        return parse(output, path: ProcessList.path)
    }

    /// `p` lines start a process, and the `n` lines after it are its addresses.
    static func parse(_ output: String, path: (Int32) -> String?) -> [AppEntry] {
        var pid: Int32 = 0
        var processPath = ""
        var seen: Set<String> = []
        var entries: [(port: Int, entry: AppEntry)] = []
        for line in output.split(separator: "\n") {
            let value = String(line.dropFirst())
            if line.first == "p" {
                pid = Int32(value) ?? 0
                processPath = path(pid) ?? ""
            } else if line.first == "n", let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]),
                      !processPath.isEmpty, pid != getpid(), seen.insert("\(pid):\(port)").inserted {
                let name = URL(filePath: processPath).lastPathComponent
                let host = value[..<colon]
                entries.append((port, .item(id: "port:\(pid):\(port)", name: ":\(port)", ScopeItem(
                    action: .quit(pid: pid), iconURL: ProcessList.iconURL(path: processPath),
                    detail: "\(name) · PID \(pid)\(host == "*" ? "" : " · \(host)")", processName: name
                ))))
            }
        }
        return entries.sorted { $0.port < $1.port }.map(\.entry)
    }
}
