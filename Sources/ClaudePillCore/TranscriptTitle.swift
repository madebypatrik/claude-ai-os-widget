import Foundation

/// Finds a chat's title in a Claude Code transcript (JSONL). The Claude app writes the title
/// as `{"type":"custom-title","customTitle":"…"}` lines and repeats them as the chat goes on,
/// so the last one wins. Generated titles (`ai-title`) are used only when no custom title exists.
public enum TranscriptTitle {
    public static let maxLength = 60

    /// Last title found in `text` (whole lines of JSONL; a cut-off first line is skipped), or nil.
    public static func lastTitle(inJSONL text: String) -> String? {
        var custom: String?
        var generated: String?
        for line in text.split(whereSeparator: \.isNewline) {
            // Cheap pre-check so we only parse the few lines that can hold a title.
            guard line.contains("-title\"") else { continue }
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = object["type"] as? String
            else { continue }
            switch type {
            case "custom-title":
                if let title = clean(object["customTitle"] as? String) { custom = title }
            case "ai-title":
                if let title = clean(object["aiTitle"] as? String) { generated = title }
            default:
                continue
            }
        }
        return custom ?? generated
    }

    static func clean(_ title: String?) -> String? {
        guard let title else { return nil }
        let short = HookEvent.shorten(title, limit: maxLength)
        return short.isEmpty ? nil : short
    }
}
