import AppKit
import Darwin

/// Brings the Claude desktop app to the front and, when possible, jumps straight to one chat
/// via Claude's own deep link (`claude://code/continue?session=<desktop session id>`).
@MainActor
enum ClaudeLauncher {
    static let bundleIdentifiers = ["com.anthropic.claudefordesktop"]

    static func isClaude(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier else { return false }
        return bundleIdentifiers.contains(id)
    }

    static var isFrontmost: Bool { isClaude(NSWorkspace.shared.frontmostApplication) }

    /// An editor that runs Claude Code as an extension (Cursor, VS Code).
    struct Editor: Equatable {
        let name: String
        let bundleIdentifier: String
        /// URL scheme the editor routes to extensions, e.g. `cursor://anthropic.claude-code/open`.
        let scheme: String
        /// Folder the editor keeps its extensions in, as it appears in the process path.
        let extensionsFolder: String

        static let all = [
            Editor(name: "Cursor", bundleIdentifier: "com.todesktop.230313mzl4w4u92", scheme: "cursor", extensionsFolder: "/.cursor/extensions/"),
            Editor(name: "VS Code", bundleIdentifier: "com.microsoft.VSCode", scheme: "vscode", extensionsFolder: "/.vscode/extensions/"),
            Editor(name: "VS Code Insiders", bundleIdentifier: "com.microsoft.VSCodeInsiders", scheme: "vscode-insiders", extensionsFolder: "/.vscode-insiders/extensions/"),
            Editor(name: "Windsurf", bundleIdentifier: "com.exafunction.windsurf", scheme: "windsurf", extensionsFolder: "/.windsurf/extensions/"),
        ]
    }

    /// Opens the chat behind a hook `session_id`: in the Claude app via its deep link, or in
    /// Cursor / VS Code via the Claude Code extension's link. Falls back to activating Claude.
    static func open(sessionId: String?, cwd: String? = nil) {
        if let sessionId, let editor = editor(forCLISession: sessionId) {
            openInEditor(editor, sessionId: sessionId, cwd: cwd)
            return
        }
        if let sessionId, let desktopId = desktopSessionId(forCLISession: sessionId),
           var components = URLComponents(string: "claude://code/continue") {
            components.queryItems = [
                URLQueryItem(name: "session", value: desktopId),
                URLQueryItem(name: "source", value: "desktop_action"),
            ]
            if let url = components.url, NSWorkspace.shared.open(url) { return }
        }
        activate()
    }

    static func activate() {
        if let running = NSWorkspace.shared.runningApplications.first(where: { isClaude($0) }) {
            running.activate()
            return
        }
        for id in bundleIdentifiers {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
    }

    /// Brings the editor window for the chat's folder forward, then asks the Claude Code
    /// extension to open that chat (`<scheme>://anthropic.claude-code/open?session=<id>`).
    private static func openInEditor(_ editor: Editor, sessionId: String, cwd: String?) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: editor.bundleIdentifier) else {
            activate()
            return
        }
        var components = URLComponents()
        components.scheme = editor.scheme
        components.host = "anthropic.claude-code"
        components.path = "/open"
        components.queryItems = [URLQueryItem(name: "session", value: sessionId)]
        let link = components.url

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let openLink = {
            // The editor sends the link to its focused window, so focus the right folder first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if let link { NSWorkspace.shared.open(link) }
            }
        }
        if let cwd, !cwd.isEmpty, FileManager.default.fileExists(atPath: cwd) {
            NSWorkspace.shared.open([URL(fileURLWithPath: cwd)], withApplicationAt: appURL, configuration: configuration) { _, _ in
                openLink()
            }
        } else {
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, _ in openLink() }
        }
    }

    private static var editorCache: [String: Editor] = [:]

    /// The editor whose Claude Code extension runs this session, found via the session's
    /// process file in `~/.claude/sessions` and the path of that process.
    static func editor(forCLISession cliId: String) -> Editor? {
        if let cached = editorCache[cliId] { return cached }
        let dir = home.appendingPathComponent(".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let object = json(at: file),
                  object["sessionId"] as? String == cliId,
                  object["entrypoint"] as? String == "claude-vscode",
                  let pid = (object["pid"] as? NSNumber)?.int32Value,
                  let path = executablePath(of: pid)
            else { continue }
            if let editor = Editor.all.first(where: { path.contains($0.extensionsFolder) }) {
                editorCache[cliId] = editor
                return editor
            }
        }
        return nil
    }

    private static func executablePath(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    // MARK: - Session id mapping

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static var cache: [String: String] = [:]

    /// Maps a Claude Code CLI session id to the desktop app's `local_…` id. Looks first at the
    /// small per-process files in `~/.claude/sessions`, then at the app's session records.
    static func desktopSessionId(forCLISession cliId: String) -> String? {
        if let cached = cache[cliId] { return cached }
        let found = fromProcessFiles(cliId) ?? fromAppRecords(cliId)
        if let found { cache[cliId] = found }
        return found
    }

    private static func fromProcessFiles(_ cliId: String) -> String? {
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

    private static func fromAppRecords(_ cliId: String) -> String? {
        let root = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let file as URL in walker
        where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
            guard let object = json(at: file) else { continue }
            if object["cliSessionId"] as? String == cliId || object["lastAssistantCliSessionId"] as? String == cliId {
                return object["sessionId"] as? String
            }
        }
        return nil
    }

    private static func json(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
