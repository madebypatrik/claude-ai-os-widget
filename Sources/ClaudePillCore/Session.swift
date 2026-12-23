import Foundation

/// Per-session agent state. Raw values encode urgency, so `max()` gives the most urgent state.
public enum AgentState: Int, Comparable, Sendable, CaseIterable {
    case idle, working, toolPending, yourTurn, needsApproval

    public static func < (lhs: AgentState, rhs: AgentState) -> Bool { lhs.rawValue < rhs.rawValue }

    /// What the UI shows: `toolPending` looks like `working` until the approval timer fires.
    public var displayState: AgentState { self == .toolPending ? .working : self }

    /// True for states that need the user (card auto-expands, notification is sent).
    public var needsAttention: Bool { self == .needsApproval || self == .yourTurn }
}

public struct Session: Identifiable, Equatable, Sendable {
    public let id: String
    public var cwd: String
    public var projectName: String
    /// Chat name from the transcript (`customTitle` or `aiTitle`). Nil until it has been read.
    public var title: String?
    /// Claude Code transcript (`transcript_path` in hook payloads), used to read `title`.
    public var transcriptPath: String?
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
    /// Pid of the session's `claude` process (from hook events). Used to look for background jobs.
    public var claudePid: Int32?
    /// True while a shell started by the session's Bash tool is still running after Claude's turn ended.
    public var hasBackgroundJob: Bool = false

    /// The background-job marker only means something when Claude itself is not working.
    public var showsBackgroundJob: Bool { hasBackgroundJob && (state == .yourTurn || state == .idle) }

    /// When the user closed the session's row. The session is still tracked but not shown until
    /// it needs the user again (see `StateMachine.dismiss`). Nil = shown.
    public var dismissedAt: Date?

    /// When the user put the session aside. A paused session is listed separately, stays silent
    /// and never expires, until the user resumes it or sends it a new prompt.
    public var pausedAt: Date?

    /// When the current answer started. Nil when there is no answer in progress, or when its length
    /// says nothing about Claude's pace (it waited for the user, or its start is unclear).
    public var turnStartedAt: Date?
    /// Claude's task list for the current answer. Nil until Claude has made one.
    public var plan: PlanProgress?

    /// The task list while Claude works, when it has enough steps to say something.
    public var visiblePlan: PlanProgress? {
        guard state.displayState == .working, let plan, plan.total >= 2 else { return nil }
        return plan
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

    /// Main label: the chat name, or the project folder when the chat has no name yet.
    public var displayName: String { title ?? projectName }

    /// "Chat name · project" when the chat has a name, otherwise just the project.
    public var fullName: String { title.map { "\($0) · \(projectName)" } ?? projectName }

    /// Folder name of `cwd`. Worktrees (`<repo>/.claude/worktrees/<name>`) are named after the repo.
    public static func projectName(for cwd: String) -> String {
        guard !cwd.isEmpty else { return "Okänt projekt" }
        var path = cwd
        if let range = path.range(of: "/.claude/worktrees/") { path = String(path[..<range.lowerBound]) }
        let name = URL(fileURLWithPath: path).lastPathComponent
        return name.isEmpty || name == "/" ? cwd : name
    }
}
