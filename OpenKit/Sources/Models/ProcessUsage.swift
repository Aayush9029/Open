import Foundation

/// Where a process runs from and what it uses.
public struct ProcessUsage: Codable, Hashable, Sendable {
    public let path: String
    public let cpu: Double
    public let kilobytes: Int

    public init(path: String, cpu: Double, kilobytes: Int) {
        self.path = path
        self.cpu = cpu
        self.kilobytes = kilobytes
    }

    public var cpuText: String { "\(Self.text(cpu))%" }

    /// Always one decimal, so that the numbers of a column line up.
    public var memoryText: String {
        let megabytes = Double(kilobytes) / 1024
        return megabytes < 1000 ? "\(Self.text(megabytes)) MB" : "\(Self.text(megabytes / 1024)) GB"
    }

    private static func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}

public enum ProcessSort: Sendable {
    case cpu, memory

    /// Highest first.
    func sorted(_ entries: [AppEntry]) -> [AppEntry] {
        entries.sorted { first, second in
            guard let first = first.item?.process, let second = second.item?.process else { return false }
            return switch self {
            case .cpu: (first.cpu, first.kilobytes) > (second.cpu, second.kilobytes)
            case .memory: (first.kilobytes, first.cpu) > (second.kilobytes, second.cpu)
            }
        }
    }
}
