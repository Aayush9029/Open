import AppKit
import Darwin

/// This user's processes, busiest first. Processes of the system need an administrator to quit.
enum ProcessList {
    private static let terminalIconURL = URL(string: "symbol:terminal.fill#graphite")!

    nonisolated static func scan() async -> [AppEntry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let capacity = size / MemoryLayout<kinfo_proc>.stride + 16
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        let count = size / MemoryLayout<kinfo_proc>.stride

        let selfPID = getpid()
        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let threadInfoSize = Int32(MemoryLayout<proc_threadinfo>.size)
        var pathBuffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var tids = [UInt64](repeating: 0, count: 128)
        var appURLCache: [Substring: URL] = [:]
        var entries: [AppEntry] = []
        entries.reserveCapacity(count)

        for i in 0..<count {
            let pid = procs[i].kp_proc.p_pid
            guard pid > 0, pid != selfPID else { continue }
            var tinfo = proc_taskinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &tinfo, taskInfoSize) == taskInfoSize else { continue }
            let pathLen = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            guard pathLen > 0 else { continue }
            let path = String(decoding: pathBuffer.prefix(Int(pathLen)), as: UTF8.self)
            guard !path.hasPrefix("(") else { continue }

            var cpuUnits: Int32 = 0
            if tinfo.pti_threadnum > 0 {
                let needed = Int(tinfo.pti_threadnum) + 8
                if tids.count < needed { tids = [UInt64](repeating: 0, count: needed) }
                let bytes = proc_pidinfo(pid, PROC_PIDLISTTHREADS, 0, &tids, Int32(tids.count * MemoryLayout<UInt64>.stride))
                let threadCount = Int(bytes) / MemoryLayout<UInt64>.stride
                for t in 0..<threadCount {
                    var th = proc_threadinfo()
                    if proc_pidinfo(pid, PROC_PIDTHREADINFO, tids[t], &th, threadInfoSize) == threadInfoSize,
                       (th.pth_flags & TH_FLAGS_IDLE) == 0 {
                        cpuUnits &+= th.pth_cpu_usage
                    }
                }
            }

            let cpu = Double(cpuUnits) / 10.0
            let kilobytes = Int(tinfo.pti_resident_size / 1024)
            entries.append(makeEntry(pid: pid, cpu: cpu, kilobytes: kilobytes, path: path, appURLCache: &appURLCache))
        }
        return ProcessSort.cpu.sorted(entries)
    }

    static func parse(_ output: String) -> [AppEntry] {
        var appURLCache: [Substring: URL] = [:]
        let selfPID = getpid()
        return ProcessSort.cpu.sorted(output.split(separator: "\n").compactMap { line -> AppEntry? in
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4, let pid = Int32(fields[0]), let cpu = Double(fields[1]), let kilobytes = Int(fields[2]),
                  pid != selfPID else { return nil }
            let path = fields[3].trimmingCharacters(in: .whitespaces)
            guard !path.hasPrefix("(") else { return nil }
            return makeEntry(pid: pid, cpu: cpu, kilobytes: kilobytes, path: path, appURLCache: &appURLCache)
        })
    }

    private nonisolated static func makeEntry(
        pid: Int32,
        cpu: Double,
        kilobytes: Int,
        path: String,
        appURLCache: inout [Substring: URL]
    ) -> AppEntry {
        let utf8 = path.utf8
        let nameStart = utf8.lastIndex(of: 0x2F).map { utf8.index(after: $0) } ?? utf8.startIndex
        let name = String(path[nameStart...])
        let iconURL: URL
        if let appEnd = findAppBundleEnd(in: utf8) {
            let prefix = path[..<appEnd]
            if let cached = appURLCache[prefix] {
                iconURL = cached
            } else {
                let url = URL(filePath: String(prefix))
                appURLCache[prefix] = url
                iconURL = url
            }
        } else {
            iconURL = terminalIconURL
        }
        return .item(id: "process:\(pid)", name: name, ScopeItem(
            action: .quit(pid: pid),
            iconURL: iconURL,
            detail: "PID \(pid)",
            process: ProcessUsage(path: path, cpu: cpu, kilobytes: kilobytes)
        ))
    }

    /// Scans raw UTF-8 bytes for `.app/` to avoid Unicode grapheme scanning on every process path.
    private nonisolated static func findAppBundleEnd(in utf8: String.UTF8View) -> String.Index? {
        var i = utf8.startIndex
        let end = utf8.endIndex
        while i < end {
            if utf8[i] == 0x2E { // '.'
                let i1 = utf8.index(after: i)
                guard i1 < end else { break }
                if utf8[i1] == 0x61 { // 'a'
                    let i2 = utf8.index(after: i1)
                    guard i2 < end else { break }
                    if utf8[i2] == 0x70 { // 'p'
                        let i3 = utf8.index(after: i2)
                        guard i3 < end else { break }
                        if utf8[i3] == 0x70 { // 'p'
                            let i4 = utf8.index(after: i3)
                            guard i4 < end else { break }
                            if utf8[i4] == 0x2F { // '/'
                                return i4
                            }
                        }
                    }
                }
            }
            i = utf8.index(after: i)
        }
        return nil
    }

    /// The system reuses process numbers, so this first makes sure that the name still fits.
    @MainActor
    static func quit(_ pid: Int32, name: String, isForced: Bool) {
        guard path(pid).map({ URL(filePath: $0).lastPathComponent }) == name else {
            return HUD.show("\(name) can’t be quit", symbol: "exclamationmark.triangle.fill")
        }
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited {
            _ = isForced ? app.forceTerminate() : app.terminate()
        } else {
            kill(pid, isForced ? SIGKILL : SIGTERM)
        }
    }

    static func path(_ pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    static func iconURL(path: String) -> URL {
        path.range(of: ".app/").map { URL(filePath: String(path[..<$0.lowerBound]) + ".app") } ?? terminalIconURL
    }
}
