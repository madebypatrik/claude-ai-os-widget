import Foundation

/// What is saved about a paused session, so it is still there after the app restarts.
public struct PausedSession: Codable, Equatable, Sendable {
    public var id: String
    public var cwd: String
    public var title: String?
    public var transcriptPath: String?
    public var pausedAt: Date

    public init(id: String, cwd: String, title: String?, transcriptPath: String?, pausedAt: Date) {
        self.id = id
        self.cwd = cwd
        self.title = title
        self.transcriptPath = transcriptPath
        self.pausedAt = pausedAt
    }
}
