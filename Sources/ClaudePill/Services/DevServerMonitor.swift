import AppKit
import ClaudePillCore
import Foundation
import Observation

/// Lists the local servers Claude started. Scans only while the card is open.
@MainActor
@Observable
final class DevServerMonitor {
    private(set) var servers: [DevServer] = []

    func refresh() async {
        let found = await Task.detached(priority: .utility) { Self.scan() }.value
        if found != servers { servers = found }
    }

    func open(_ server: DevServer) {
        NSWorkspace.shared.open(server.url)
    }

    /// Stops the server and the wrappers Claude started it with (npm exec, the shell).
    func stop(_ server: DevServer) {
        for pid in server.processChain { kill(pid, SIGTERM) }
        servers.removeAll { $0.id == server.id }
        Task {
            try? await Task.sleep(for: .seconds(1))
            await refresh()
        }
    }

    /// Previews only.
    func setForPreview(_ servers: [DevServer]) { self.servers = servers }

    nonisolated static func scan() -> [DevServer] {
        let listeners = DevServerScan.listeners(fromLsof: run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"]))
        guard !listeners.isEmpty else { return [] }
        let processes = DevServerScan.processes(fromPS: run("/bin/ps", ["-axo", "pid=,ppid=,args="]))
        let pids = Set(listeners.map(\.pid)).map(String.init).joined(separator: ",")
        let folders = DevServerScan.folders(fromLsof: run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-p", pids, "-Fpn"]))
        return DevServerScan.servers(
            listeners: listeners,
            processes: processes,
            folders: folders,
            home: FileManager.default.homeDirectoryForCurrentUser.path
        )
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
