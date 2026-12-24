import Foundation

/// Reads the Claude desktop app's own session records
/// (`~/Library/Application Support/Claude/claude-code-sessions/…/local_<id>.json`).
/// They hold the `local_…` id used by deep links and the chat title the app shows, which is
/// the only place a title exists for chats started as side sessions.
enum DesktopSessions {
    private struct Record {
        let url: URL
        let desktopId: String
        var modified: Date?
        var title: String?
        var parentDesktopId: String?
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let root = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    nonisolated(unsafe) private static var records: [String: Record] = [:]
    /// CLI ids with no record yet, and when we last looked (records can appear a moment later).
    nonisolated(unsafe) private static var misses: [String: Date] = [:]
    private static let retryAfter: TimeInterval = 30

    /// The desktop app's `local_…` id for a Claude Code CLI session id, if the app owns it.
    static func desktopId(forCLISession cliId: String) -> String? {
        record(for: cliId)?.desktopId
    }

    /// The chat title the desktop app shows.
    static func title(forCLISession cliId: String) -> String? {
        currentRecord(for: cliId)?.title
    }

    /// The `local_…` id of the chat that started this one as a side chat.
    static func parentDesktopId(forCLISession cliId: String) -> String? {
        currentRecord(for: cliId)?.parentDesktopId
    }

    /// The record with its contents. Re-read only when the file changed.
    private static func currentRecord(for cliId: String) -> Record? {
        guard var record = record(for: cliId) else { return nil }
        let modified = (try? record.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if modified != record.modified || record.modified == nil {
            if let object = json(at: record.url) {
                let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                record.title = title?.isEmpty == false ? title : nil
                let detached = object["lineageDetached"] as? Bool ?? false
                record.parentDesktopId = detached ? nil : (object["spawnedFrom"] as? [String: Any])?["sessionId"] as? String
            }
            record.modified = modified
            records[cliId] = record
        }
        return record
    }

    // MARK: - Lookup

    private static func record(for cliId: String) -> Record? {
        if let cached = records[cliId] { return cached }
        if let missed = misses[cliId], Date().timeIntervalSince(missed) < retryAfter { return nil }

        // Fast path: the live process file names the desktop id, so the record's file name is known.
        if let desktopId = desktopIdFromProcessFiles(cliId), let url = recordURL(named: "\(desktopId).json") {
            return remember(Record(url: url, desktopId: desktopId), for: cliId)
        }
        // Slow path: look through the records, only parsing files that mention the id.
        if let found = scanRecords(for: cliId) {
            return remember(found, for: cliId)
        }
        misses[cliId] = Date()
        return nil
    }

    private static func remember(_ record: Record, for cliId: String) -> Record {
        records[cliId] = record
        misses[cliId] = nil
        return record
    }

    private static func desktopIdFromProcessFiles(_ cliId: String) -> String? {
        let dir = home.appendingPathComponent(".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let object = json(at: file),
                  object["sessionId"] as? String == cliId,
                  let host = object["hostSessionId"] as? String, host.hasPrefix("local_")
            else { continue }
            return host
        }
        return nil
    }

    /// Records live two folder levels down (account / organization).
    private static func recordURL(named name: String) -> URL? {
        for level1 in subfolders(of: root) {
            for level2 in subfolders(of: level1) {
                let candidate = level2.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            }
        }
        return nil
    }

    private static func scanRecords(for cliId: String) -> Record? {
        let needle = Data(cliId.utf8)
        for level1 in subfolders(of: root) {
            for level2 in subfolders(of: level1) {
                let files = (try? FileManager.default.contentsOfDirectory(at: level2, includingPropertiesForKeys: nil)) ?? []
                for file in files where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
                    guard let data = try? Data(contentsOf: file), data.range(of: needle) != nil,
                          let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                          object["cliSessionId"] as? String == cliId || object["lastAssistantCliSessionId"] as? String == cliId,
                          let desktopId = object["sessionId"] as? String
                    else { continue }
                    return Record(url: file, desktopId: desktopId)
                }
            }
        }
        return nil
    }

    private static func subfolders(of url: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private static func json(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
