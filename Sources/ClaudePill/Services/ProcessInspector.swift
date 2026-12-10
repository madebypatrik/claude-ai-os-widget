import ClaudePillCore
import Darwin
import Foundation

/// Reads the process table (own user's processes only) to find background jobs of a `claude` process.
enum ProcessInspector {
    enum Result: Equatable {
        /// The pid no longer belongs to a `claude` process (exited, or reused by something else).
        case gone
        case running(hasBackgroundJob: Bool)
    }

    static func inspect(claudePid pid: Int32) -> Result {
        guard let path = executablePath(pid), BackgroundJobDetector.isClaudeExecutable(path) else { return .gone }
        let children = childPids(of: pid).map(arguments(of:))
        return .running(hasBackgroundJob: BackgroundJobDetector.hasBackgroundJob(childArguments: children))
    }

    private static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func childPids(of pid: Int32) -> [Int32] {
        var capacity = 64
        while capacity <= 4096 {
            var buffer = [Int32](repeating: 0, count: capacity)
            let count = Int(proc_listchildpids(pid, &buffer, Int32(capacity * MemoryLayout<Int32>.size)))
            guard count >= 0 else { return [] }
            if count < capacity { return Array(buffer.prefix(count)).filter { $0 > 0 } }
            capacity *= 4
        }
        return []
    }

    private static func arguments(of pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var data = Data(count: size)
        let ok = data.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) == 0 }
        guard ok else { return [] }
        return BackgroundJobDetector.parseProcArgs(data.prefix(size))
    }
}
