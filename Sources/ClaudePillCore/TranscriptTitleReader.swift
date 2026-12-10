import Foundation

/// Reads chat names from Claude Code transcripts. Transcripts can be tens of MB, so each file is
/// read once and then only the bytes appended since the last read.
public actor TranscriptTitleReader {
    private struct FileState {
        var offset: UInt64 = 0
        var partialLine = Data()
        var title = TranscriptTitle()
    }

    private let home: String
    private var files: [String: FileState] = [:]
    private static let chunkSize = 1 << 20

    public init(home: String = FileManager.default.homeDirectoryForCurrentUser.path) {
        self.home = home
    }

    /// Current chat name for the transcript, or nil if it has none or cannot be read.
    public func title(transcriptPath: String) -> String? {
        guard let path = TranscriptTitle.allowedPath(transcriptPath, home: home),
              let handle = FileHandle(forReadingAtPath: path)
        else { return nil }
        defer { try? handle.close() }

        var state = files[path] ?? FileState()
        let size = (try? handle.seekToEnd()) ?? 0
        if size < state.offset { state = FileState() } // file was replaced or truncated
        guard size > state.offset else { return state.title.title }

        do {
            try handle.seek(toOffset: state.offset)
            while let chunk = try handle.read(upToCount: Self.chunkSize), !chunk.isEmpty {
                state.offset += UInt64(chunk.count)
                var buffer = state.partialLine + chunk
                while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    state.title.consume(line: buffer[buffer.startIndex..<newline])
                    buffer = buffer[buffer.index(after: newline)...]
                }
                state.partialLine = Data(buffer)
            }
        } catch {
            return state.title.title
        }
        files[path] = state
        return state.title.title
    }

    public func forget(transcriptPath: String) {
        guard let path = TranscriptTitle.allowedPath(transcriptPath, home: home) else { return }
        files[path] = nil
    }
}
