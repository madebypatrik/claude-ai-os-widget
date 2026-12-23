import ClaudePillCore
import Foundation

/// Asks Claude Sonnet, through the user's own `claude` CLI, which group a chat belongs to.
/// Only the chat title and the project folder name are sent.
enum GroupClassifier {
    static var executable: URL? {
        ["\(NSHomeDirectory())/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Blocks until the CLI answers (at most `timeout` seconds). Nil when there is no usable answer.
    static func classify(title: String, project: String, groups: [SessionGroup], timeout: TimeInterval = 60) -> String? {
        guard let executable else { return nil }
        let process = Process()
        process.executableURL = executable
        // No tools, hooks, settings, MCP servers or saved transcript: one question, one answer.
        // Without this the call would show up as a session in the widget itself.
        process.arguments = [
            "--print", "--model", "sonnet", "--tools", "", "--setting-sources", "",
            "--settings", #"{"disableAllHooks":true}"#, "--strict-mcp-config", "--disable-slash-commands",
            "--no-session-persistence", "--system-prompt", SessionGroup.instructions(for: groups),
        ]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if process.isRunning { process.terminate() }
        }
        // The title goes through stdin so it never shows in the process list.
        try? input.fileHandleForWriting.write(contentsOf: Data(SessionGroup.question(title: title, project: project).utf8))
        try? input.fileHandleForWriting.close()
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return SessionGroup.parse(String(decoding: data, as: UTF8.self), groups: groups)
    }
}
