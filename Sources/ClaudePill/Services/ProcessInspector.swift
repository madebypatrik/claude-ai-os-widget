import ClaudePillCore
import Darwin
import Foundation

/// Looks at a Claude Code process's direct children for background jobs. Only whether a job
/// runs is kept, never the command.
enum ProcessInspector {
    /// Servers don't count: they run until someone stops them and have their own list in the card.
    static func hasBackgroundJob(claudePid pid: Int32) -> Bool {
        childPids(of: pid).contains { BackgroundJobDetector.isToolShell(arguments(of: $0)) && !isServer($0) }
    }

    /// True if the process or anything it started listens on a TCP port.
    private static func isServer(_ pid: Int32, depth: Int = 0) -> Bool {
        listens(pid) || (depth < 8 && childPids(of: pid).contains { isServer($0, depth: depth + 1) })
    }

    private static func listens(_ pid: Int32) -> Bool {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return false }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, size)
        guard used > 0 else { return false }
        return files.prefix(Int(used) / stride).contains { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return false }
            var info = socket_fdinfo()
            let length = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, length) == length else { return false }
            return info.psi.soi_kind == Int32(SOCKINFO_TCP) && info.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN
        }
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
