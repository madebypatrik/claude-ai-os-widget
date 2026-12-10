import Foundation

/// Decides from a `claude` process's direct children whether a background job is running.
///
/// Claude Code's Bash tool runs every command as `<shell> -c source ~/.claude/shell-snapshots/… && …`,
/// both in the foreground and with `run_in_background`. MCP servers and hook commands are children
/// too, but never load a shell snapshot. So once Claude's turn has ended, a child shell with a
/// snapshot in its arguments is a job that is still running.
public enum BackgroundJobDetector {
    public static let snapshotMarker = "/.claude/shell-snapshots/"

    /// True if one child's arguments show a Bash-tool shell. Only presence is checked;
    /// the command itself is never kept or shown.
    public static func hasBackgroundJob(childArguments: [[String]]) -> Bool {
        childArguments.contains(where: isToolShell)
    }

    public static func isToolShell(_ arguments: [String]) -> Bool {
        arguments.contains { $0.contains(snapshotMarker) }
    }

    /// True if `path` is the Claude Code binary (`…/claude`), used to guard against pid reuse.
    public static func isClaudeExecutable(_ path: String) -> Bool {
        (path as NSString).lastPathComponent == "claude"
    }

    /// Splits a `KERN_PROCARGS2` buffer into arguments: argc (Int32), exec path, padding NULs,
    /// then argc NUL-terminated strings.
    public static func parseProcArgs(_ data: Data) -> [String] {
        guard data.count > MemoryLayout<Int32>.size else { return [] }
        let argc = data.prefix(4).withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard argc > 0 else { return [] }
        var index = data.startIndex + 4
        // Skip the exec path and the NUL padding after it.
        while index < data.endIndex, data[index] != 0 { index += 1 }
        while index < data.endIndex, data[index] == 0 { index += 1 }
        var arguments: [String] = []
        while index < data.endIndex, arguments.count < argc {
            let start = index
            while index < data.endIndex, data[index] != 0 { index += 1 }
            arguments.append(String(decoding: data[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }
}
