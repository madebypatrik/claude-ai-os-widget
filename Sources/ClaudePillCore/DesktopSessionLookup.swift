import Foundation

/// Finds the Claude desktop app's id (`local_…`) for a Claude Code session, so a click can open
/// that exact chat with `claude://code/continue?session=local_…`.
///
/// Hook payloads carry the CLI session id. The desktop app keeps one JSON file per chat,
/// `<root>/<account>/<org>/local_<id>.json`, holding `"cliSessionId":"<cli id>"`. Sessions
/// started in a terminal have no such file and return nil.
public enum DesktopSessionLookup {
    /// Default root: `~/Library/Application Support/Claude/claude-code-sessions`.
    public static func defaultRoot(home: String) -> URL {
        URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
    }

    /// Same check the desktop app applies to `?session=`.
    public static func isValidDesktopId(_ id: String) -> Bool {
        id.range(of: #"^local_[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil
    }

    static func isValidCLIId(_ id: String) -> Bool {
        id.range(of: #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#,
                 options: .regularExpression) != nil
    }

    /// The `local_…` id of the desktop chat running `cliSessionId`, or nil.
    public static func desktopId(forCLISession cliSessionId: String, root: URL) -> String? {
        guard isValidCLIId(cliSessionId) else { return nil }
        let needle = Data("\"cliSessionId\":\"\(cliSessionId)\"".utf8)
        let fm = FileManager.default
        guard let accounts = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        for account in accounts {
            guard let orgs = try? fm.contentsOfDirectory(at: account, includingPropertiesForKeys: nil) else { continue }
            for org in orgs {
                guard let files = try? fm.contentsOfDirectory(at: org, includingPropertiesForKeys: nil) else { continue }
                for file in files where file.pathExtension == "json" {
                    let id = file.deletingPathExtension().lastPathComponent
                    guard isValidDesktopId(id),
                          let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                          data.range(of: needle) != nil
                    else { continue }
                    return id
                }
            }
        }
        return nil
    }

    /// `claude://code/continue?session=local_…`, or nil for an invalid id.
    public static func continueURL(desktopId: String) -> URL? {
        guard isValidDesktopId(desktopId) else { return nil }
        return URL(string: "claude://code/continue?session=\(desktopId)")
    }
}
