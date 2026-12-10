import Foundation

/// The chat name of a Claude Code session, read from its transcript (JSONL).
///
/// Claude Code appends `{"type":"custom-title","customTitle":…}` when a chat is named or renamed
/// (by the user or the desktop app) and `{"type":"ai-title","aiTitle":…}` when it names the chat
/// itself. The latest custom title wins; otherwise the latest AI title is used.
public struct TranscriptTitle: Sendable, Equatable {
    public private(set) var customTitle: String?
    public private(set) var aiTitle: String?

    public init() {}

    public var title: String? { customTitle ?? aiTitle }

    /// Cheap pre-filter so only title lines are JSON-decoded.
    static let marker = Data("-title\"".utf8)

    /// Feeds one transcript line (without the newline). Lines that are not title entries are ignored.
    public mutating func consume(line: Data) {
        guard line.range(of: Self.marker) != nil,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String
        else { return }
        switch type {
        case "custom-title":
            if let title = Self.clean(object["customTitle"]) { customTitle = title }
        case "ai-title":
            if let title = Self.clean(object["aiTitle"]) { aiTitle = title }
        default:
            break
        }
    }

    public mutating func consume(line: String) { consume(line: Data(line.utf8)) }

    private static func clean(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let title = HookEvent.shorten(string, limit: 120)
        return title.isEmpty ? nil : title
    }

    /// Only transcripts inside `<home>/.claude/projects` with a `.jsonl` extension are read, so a
    /// payload cannot make the app open arbitrary files. Returns the resolved path, or nil.
    public static func allowedPath(_ path: String, home: String) -> String? {
        guard !path.isEmpty else { return nil }
        let resolved = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        let root = URL(fileURLWithPath: home).appendingPathComponent(".claude/projects")
            .standardizedFileURL.resolvingSymlinksInPath().path
        guard resolved.hasPrefix(root + "/"), resolved.hasSuffix(".jsonl") else { return nil }
        return resolved
    }
}
