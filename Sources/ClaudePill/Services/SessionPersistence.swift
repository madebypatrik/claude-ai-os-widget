import ClaudePillCore
import Foundation

/// Keeps the session list across app restarts (updates, crashes, logging out and in).
/// Stored in `~/Library/Application Support/ClaudePill/sessions.json`.
enum SessionPersistence {
    private static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("ClaudePill/sessions.json")
    }

    static func load() -> StateMachine.Snapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(StateMachine.Snapshot.self, from: data)
    }

    static func save(_ snapshot: StateMachine.Snapshot) {
        let url = fileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        } catch {
            NSLog("ClaudePill: could not save sessions: \(error)")
        }
    }
}

/// Which Claude Code sessions still have a running process. Claude Code writes one file per
/// process to `~/.claude/sessions/<pid>.json` with the session id it is running.
enum ClaudeProcesses {
    /// Session ids of running processes, or nil when Claude Code keeps no process files here.
    static func liveSessionIds() -> Set<String>? { livePids().map { Set($0.keys) } }

    /// Session id → pid of its running process.
    static func livePids() -> [String: Int32]? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return nil
        }
        var pids: [String: Int32] = [:]
        for file in files where file.pathExtension == "json" {
            guard let pid = Int32(file.deletingPathExtension().lastPathComponent), isRunning(pid),
                  let data = try? Data(contentsOf: file),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = object["sessionId"] as? String
            else { continue }
            pids[id] = pid
        }
        return pids
    }

    private static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
