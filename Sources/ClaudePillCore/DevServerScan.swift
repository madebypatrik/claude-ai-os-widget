import Foundation

/// A local server (e.g. `next dev`) that Claude started, found by its listening TCP port.
public struct DevServer: Identifiable, Equatable, Sendable {
    public var id: String { "\(pid):\(port)" }
    public var port: Int
    /// The process that listens on the port.
    public var pid: Int32
    /// The listener and its parents up to the process Claude (or launchd) started. Stopping the
    /// server stops all of them, so wrappers like `npm exec` don't linger.
    public var processChain: [Int32]
    /// Working folder of the listener, e.g. `/Users/dev/projects/my-app`.
    public var folder: String

    public init(port: Int, pid: Int32, processChain: [Int32], folder: String) {
        self.port = port
        self.pid = pid
        self.processChain = processChain
        self.folder = folder
    }

    public var projectName: String { Session.projectName(for: folder) }
    public var url: URL { URL(string: "http://localhost:\(port)")! }
}

/// Finds Claude-started servers from the output of `lsof` and `ps`. Pure text in, servers out,
/// so the rules are unit-testable.
public enum DevServerScan {
    public struct Process: Equatable, Sendable {
        public var ppid: Int32
        public var args: String
        public init(ppid: Int32, args: String) { self.ppid = ppid; self.args = args }
    }

    /// `lsof -nP -iTCP -sTCP:LISTEN -Fpn` → (pid, port), one per port.
    public static func listeners(fromLsof text: String) -> [(pid: Int32, port: Int)] {
        var result: [(Int32, Int)] = []
        var seen = Set<String>()
        var pid: Int32?
        for line in text.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = line.dropFirst()
            if tag == "p" { pid = Int32(value) }
            if tag == "n", let pid, let colon = value.lastIndex(of: ":"),
               let port = Int(value[value.index(after: colon)...]),
               seen.insert("\(pid):\(port)").inserted {
                result.append((pid, port))
            }
        }
        return result
    }

    /// `ps -axo pid=,ppid=,args=` → pid: process.
    public static func processes(fromPS text: String) -> [Int32: Process] {
        var result: [Int32: Process] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count >= 2, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { continue }
            result[pid] = Process(ppid: ppid, args: parts.count == 3 ? String(parts[2]) : "")
        }
        return result
    }

    /// `lsof -a -d cwd -p <pids> -Fpn` → pid: working folder.
    public static func folders(fromLsof text: String) -> [Int32: String] {
        var result: [Int32: String] = [:]
        var pid: Int32?
        for line in text.split(separator: "\n") {
            guard let tag = line.first else { continue }
            if tag == "p" { pid = Int32(line.dropFirst()) }
            if tag == "n", let pid { result[pid] = String(line.dropFirst()) }
        }
        return result
    }

    /// Servers whose process tree leads back to Claude (the app or the CLI). MCP servers are
    /// left out. Servers whose parent ended (now owned by launchd) count when they run from a
    /// project folder in `home`, which is where a chat that was closed leaves its dev server.
    public static func servers(
        listeners: [(pid: Int32, port: Int)],
        processes: [Int32: Process],
        folders: [Int32: String],
        home: String
    ) -> [DevServer] {
        var byPort: [Int: DevServer] = [:]
        for (pid, port) in listeners {
            guard let me = processes[pid], !isClaude(me.args), let folder = folders[pid] else { continue }
            var chain = [pid]
            var current = me
            var startedByClaude = false
            var orphan = false
            while true {
                let parent = current.ppid
                if parent <= 1 { orphan = true; break }
                guard let next = processes[parent] else { break }
                if isClaude(next.args) { startedByClaude = true; break }
                chain.append(parent)
                current = next
                if chain.count > 30 { break }
            }
            if chain.contains(where: { isMCP(processes[$0]?.args ?? "") }) { continue }
            let projectFolder = orphan && !startedByClaude && isProjectFolder(folder, home: home)
                && !chain.contains(where: { isAppBundle(processes[$0]?.args ?? "") })
            guard startedByClaude || projectFolder else { continue }
            if byPort[port] == nil {
                byPort[port] = DevServer(port: port, pid: pid, processChain: chain, folder: folder)
            }
        }
        return byPort.values.sorted { $0.port < $1.port }
    }

    static func isClaude(_ args: String) -> Bool {
        // Match on the bundle path: it can contain spaces ("Application Support"), and missing it
        // would list a chat's own process as a server with a stop button.
        if args.lowercased().contains("/claude.app/contents/macos/claude") { return true }
        let program = args.split(separator: " ").first.map { String($0) } ?? ""
        return (program as NSString).lastPathComponent == "claude"
    }

    static func isMCP(_ args: String) -> Bool { args.lowercased().contains("mcp") }

    static func isAppBundle(_ args: String) -> Bool { args.contains(".app/Contents/") }

    static func isProjectFolder(_ folder: String, home: String) -> Bool {
        folder.hasPrefix(home + "/") && !folder.hasPrefix(home + "/Library/") && !folder.hasPrefix(home + "/.")
    }
}
