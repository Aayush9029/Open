import AppKit

/// This user's processes, busiest first. Processes of the system need an administrator to quit.
enum ProcessList {
    static func scan() async -> [AppEntry] {
        guard let output = await Subprocess.output("/bin/ps", ["-xo", "pid=,pcpu=,rss=,comm="]) else { return [] }
        return parse(output)
    }

    static func parse(_ output: String) -> [AppEntry] {
        output.split(separator: "\n").compactMap { line -> (cpu: Double, memory: Int, entry: AppEntry)? in
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4, let pid = Int32(fields[0]), let cpu = Double(fields[1]), let kilobytes = Int(fields[2]),
                  pid != getpid() else { return nil }
            let path = fields[3].trimmingCharacters(in: .whitespaces)
            guard !path.hasPrefix("(") else { return nil }
            let name = URL(filePath: path).lastPathComponent
            let memory = Int64(kilobytes * 1024).formatted(.byteCount(style: .memory))
            let app = path.range(of: ".app/").map { URL(filePath: String(path[..<$0.lowerBound]) + ".app") }
            return (cpu, kilobytes, .item(id: "process:\(pid)", name: name, ScopeItem(
                action: .quit(pid: pid),
                iconURL: app ?? URL(string: "symbol:terminal.fill")!,
                detail: "PID \(pid)",
                sourceName: "\(cpu.formatted(.number.precision(.fractionLength(1))))%  \(memory)",
                sourceURL: URL(string: "symbol:cpu.fill")!
            )))
        }
        .sorted { ($0.cpu, $0.memory) > ($1.cpu, $1.memory) }
        .map(\.entry)
    }

    /// The system reuses process numbers, so this first makes sure that the name still fits.
    @MainActor
    static func quit(_ pid: Int32, name: String, isForced: Bool) {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0, URL(filePath: String(decoding: buffer.prefix(Int(length)), as: UTF8.self)).lastPathComponent == name else {
            return HUD.show("\(name) can’t be quit", symbol: "exclamationmark.triangle.fill")
        }
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited {
            _ = isForced ? app.forceTerminate() : app.terminate()
        } else {
            kill(pid, isForced ? SIGKILL : SIGTERM)
        }
    }
}
