import Foundation

/// Per-session agent state. Raw values encode urgency, so `max()` gives the most urgent state.
public enum AgentState: Int, Comparable, Sendable, CaseIterable, Codable {
    case idle, working, toolPending, yourTurn, needsApproval

    public static func < (lhs: AgentState, rhs: AgentState) -> Bool { lhs.rawValue < rhs.rawValue }

    /// What the UI shows: `toolPending` looks like `working` until the approval timer fires.
    public var displayState: AgentState { self == .toolPending ? .working : self }

    /// True for states that need the user (card auto-expands, notification is sent).
    public var needsAttention: Bool { self == .needsApproval || self == .yourTurn }
}

public struct Session: Identifiable, Equatable, Sendable, Codable {
    public let id: String
    public var cwd: String
    public var projectName: String
    /// The chat's title from its transcript (e.g. "Fix login bug"). Nil until known.
    public var title: String?
    /// The desktop app's id for this chat, and for the chat that started it as a side chat.
    public var desktopId: String?
    public var parentDesktopId: String?
    public var state: AgentState
    public var pendingTool: ToolSummary?
    /// When the current (displayed) state started. Kept from PreToolUse when escalating to
    /// `needsApproval`, so the card shows the full waiting time.
    public var stateSince: Date
    public var lastEventAt: Date
    /// When a `toolPending` session escalates to `needsApproval`. Nil for auto-approved tools.
    public var approvalDeadline: Date?
    /// Number of PreToolUse events without a matching PostToolUse (parallel tool calls).
    public var pendingToolCount: Int
    /// Optional so session lists saved by older versions still load.
    private var backgroundJob: Bool?
    /// When the user put the session aside. A paused session is listed separately, stays silent
    /// and never expires, until the user resumes it or sends it a new prompt.
    public var pausedAt: Date?

    /// True while a background shell started by the session's Bash tool is still running.
    public var hasBackgroundJob: Bool {
        get { backgroundJob ?? false }
        set { backgroundJob = newValue ? true : nil }
    }

    /// The one state to show. A chat whose turn is over but still has a job running is not done yet,
    /// so it shows as working. A request for approval always shows.
    public var shownState: AgentState {
        hasBackgroundJob && (state == .yourTurn || state == .idle) ? .working : state.displayState
    }

    public init(
        id: String,
        cwd: String,
        state: AgentState = .idle,
        pendingTool: ToolSummary? = nil,
        stateSince: Date,
        lastEventAt: Date,
        approvalDeadline: Date? = nil,
        pendingToolCount: Int = 0
    ) {
        self.id = id
        self.cwd = cwd
        self.projectName = Session.projectName(for: cwd)
        self.state = state
        self.pendingTool = pendingTool
        self.stateSince = stateSince
        self.lastEventAt = lastEventAt
        self.approvalDeadline = approvalDeadline
        self.pendingToolCount = pendingToolCount
    }

    /// What the UI calls this session: the chat title, or the folder name when there is none.
    public var displayName: String { title ?? projectName }

    /// Project and chat together, e.g. "my-app · Fix login bug". Just the project without a title.
    public var fullName: String {
        guard let title, title != projectName else { return projectName }
        return "\(projectName) · \(title)"
    }

    public static func projectName(for cwd: String) -> String {
        guard !cwd.isEmpty else { return "Okänt projekt" }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return name.isEmpty || name == "/" ? cwd : name
    }
}
