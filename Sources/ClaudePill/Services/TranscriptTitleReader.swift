import ClaudePillCore
import Foundation

/// Reads a chat title from the end of a Claude Code transcript. Transcripts can be many MB,
/// so only the tail is read; the Claude app repeats the title line often, so it is nearly always there.
enum TranscriptTitleReader {
    static let tailBytes: UInt64 = 512 * 1024

    static func title(atPath path: String) -> String? {
        guard path.hasSuffix(".jsonl"), let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > tailBytes ? size - tailBytes : 0
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.readToEnd(),
              let text = String(data: data, encoding: .utf8) ?? String(data: data.dropFirst(4), encoding: .utf8)
        else { return nil }
        return TranscriptTitle.lastTitle(inJSONL: text)
    }
}
