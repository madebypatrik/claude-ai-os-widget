import Foundation

public struct StateMachineConfig: Sendable, Equatable {
    /// Time a tool may stay between PreToolUse and PostToolUse before we assume it waits for approval.
    public var approvalDelay: TimeInterval
    /// A `yourTurn` session without events for this long is removed. Nil = stays until the
    /// session continues or ends (sessions waiting for the user are then never auto-removed).
    public var yourTurnTimeout: TimeInterval?
    /// A session that only started ("Redo") is removed after this long without events.
    public var idleTimeout: TimeInterval
    /// Any session without events for this long is removed (crashed / closed windows).
    public var staleTimeout: TimeInterval
    /// Tools that never need approval and therefore never start the approval timer.
    public var autoApprovedTools: Set<String>
    /// Timer heuristic (no PostToolUse within `approvalDelay` = waiting). Off for Claude Code,
    /// which reports approvals explicitly via PermissionRequest / Notification.
    public var useApprovalTimer: Bool

    public init(
        approvalDelay: TimeInterval = 3,
        yourTurnTimeout: TimeInterval? = nil,
        idleTimeout: TimeInterval = 30 * 60,
        staleTimeout: TimeInterval = 2 * 60 * 60,
        autoApprovedTools: Set<String> = [],
        useApprovalTimer: Bool = false
    ) {
        self.approvalDelay = approvalDelay
        self.yourTurnTimeout = yourTurnTimeout
        self.idleTimeout = idleTimeout
        self.staleTimeout = staleTimeout
        self.autoApprovedTools = autoApprovedTools
        self.useApprovalTimer = useApprovalTimer
    }
}

public struct StateTransition: Equatable, Sendable {
    public var sessionId: String
    public var from: AgentState
    public var to: AgentState
    /// The session after the transition, or nil if it was removed.
    public var session: Session?
}

/// Pure state logic from spec §6. Time is always passed in, so it is fully unit-testable.
public struct StateMachine: Sendable {
    public var config: StateMachineConfig
    public private(set) var sessions: [String: Session] = [:]
    /// Lengths in seconds of the latest finished answers, oldest first (see `TurnEstimator`).
    public private(set) var turnDurations: [TimeInterval]

    public init(config: StateMachineConfig = StateMachineConfig(), turnDurations: [TimeInterval] = []) {
        self.config = config
        self.turnDurations = Array(turnDurations.suffix(TurnEstimator.historyLimit))
    }

    // MARK: - Queries

    /// Most urgent displayed state across sessions (`needsApproval` > `yourTurn` > `working` > `idle`).
    public var aggregateState: AgentState {
        visibleSessions.map(\.state.displayState).max() ?? .idle
    }

    /// Sessions the user has not closed.
    private var visibleSessions: [Session] { sessions.values.filter { $0.dismissedAt == nil && $0.pausedAt == nil } }

    /// Sessions the user put aside, in the order they were paused.
    public var pausedSessions: [Session] {
        sessions.values.filter { $0.pausedAt != nil }
            .sorted { ($0.pausedAt!, $0.id) < ($1.pausedAt!, $1.id) }
    }

    /// Puts a session aside. Returns a transition without a session, like `remove`,
    /// so notifications and reminders are cleared.
    @discardableResult
    public mutating func pause(sessionId: String, now: Date = Date()) -> StateTransition? {
        guard let session = sessions[sessionId], session.pausedAt == nil else { return nil }
        sessions[sessionId]?.pausedAt = now
        sessions[sessionId]?.dismissedAt = nil
        return StateTransition(sessionId: sessionId, from: session.state, to: .idle, session: nil)
    }

    /// Brings a paused session back to the list.
    public mutating func resume(sessionId: String, now: Date = Date()) {
        guard sessions[sessionId]?.pausedAt != nil else { return }
        sessions[sessionId]?.pausedAt = nil
        sessions[sessionId]?.lastEventAt = now // the expiry timers start over
    }

    public var pausedSnapshot: [PausedSession] {
        pausedSessions.map {
            PausedSession(id: $0.id, cwd: $0.cwd, title: $0.title, transcriptPath: $0.transcriptPath, pausedAt: $0.pausedAt!)
        }
    }

    /// Puts back the paused sessions saved before a restart.
    public mutating func restore(_ paused: [PausedSession]) {
        for saved in paused where sessions[saved.id] == nil {
            var session = Session(id: saved.id, cwd: saved.cwd, stateSince: saved.pausedAt, lastEventAt: saved.pausedAt)
            session.title = saved.title
            session.transcriptPath = saved.transcriptPath
            session.pausedAt = saved.pausedAt
            sessions[saved.id] = session
        }
    }

    /// Visible sessions sorted by urgency, then by how long they have waited.
    public var orderedSessions: [Session] {
        visibleSessions.sorted {
            if $0.state.displayState != $1.state.displayState {
                return $0.state.displayState > $1.state.displayState
            }
            if $0.stateSince != $1.stateSince { return $0.stateSince < $1.stateSince }
            return $0.id < $1.id
        }
    }

    public var attentionSessions: [Session] { orderedSessions.filter { $0.state.needsAttention } }

    /// Upper bound in minutes for how long a working session has left, or nil when unknown.
    public func minutesLeft(for session: Session, now: Date) -> Int? {
        guard session.state.displayState == .working, let start = session.turnStartedAt else { return nil }
        return TurnEstimator.minutesLeft(elapsed: now.timeIntervalSince(start), history: turnDurations)
    }

    // MARK: - Events

    @discardableResult
    public mutating func handle(_ event: HookEvent, now: Date = Date()) -> [StateTransition] {
        let kind = event.kind
        guard kind != .unknown else {
            sessions[event.sessionId]?.lastEventAt = now
            return []
        }
        if kind == .sessionEnd {
            // A paused chat is kept after its process ends; the user comes back to it later.
            if sessions[event.sessionId]?.pausedAt != nil { return [] }
            return remove(sessionId: event.sessionId).map { [$0] } ?? []
        }

        var session = sessions[event.sessionId]
            ?? Session(id: event.sessionId, cwd: event.cwd ?? "", stateSince: now, lastEventAt: now)
        if let cwd = event.cwd, !cwd.isEmpty, cwd != session.cwd {
            session.cwd = cwd
            session.projectName = Session.projectName(for: cwd)
        }
        if let path = event.transcriptPath, !path.isEmpty { session.transcriptPath = path }
        if let pid = event.claudePid { session.claudePid = pid }
        session.lastEventAt = now
        let previous = session.state

        switch kind {
        case .sessionStart:
            break // registers the session as "Redo" (idle)

        case .userPromptSubmit:
            // A prompt while Claude seems to work was queued or followed an interrupt: the start is unclear.
            session.turnStartedAt = session.state.displayState == .working ? nil : now
            session.plan = nil
            Self.set(&session, to: .working, now: now)
            Self.clearTool(&session)

        case .preToolUse:
            session.pendingToolCount += 1
            if let update = event.planUpdate {
                var plan = session.plan ?? PlanProgress()
                plan.apply(update)
                session.plan = plan
            }
            let summary = event.toolSummary
            let autoApproved = !config.useApprovalTimer
                || (event.toolName.map { config.autoApprovedTools.contains($0) } ?? false)
            if let summary, summary.asksUser {
                // AskUserQuestion / ExitPlanMode: Claude is waiting for you right away.
                if session.state != .needsApproval { Self.set(&session, to: .needsApproval, now: now) }
                session.pendingTool = summary
                session.approvalDeadline = nil
                break
            }
            switch session.state {
            case .needsApproval:
                break // Still waiting for the user; keep showing the first blocked tool.
            case .toolPending:
                if !autoApproved, session.approvalDeadline == nil {
                    session.pendingTool = summary
                    session.approvalDeadline = now.addingTimeInterval(config.approvalDelay)
                }
            default:
                Self.set(&session, to: .toolPending, now: now)
                session.pendingTool = summary
                session.approvalDeadline = autoApproved ? nil : now.addingTimeInterval(config.approvalDelay)
            }

        case .postToolUse:
            session.pendingToolCount = max(0, session.pendingToolCount - 1)
            // Show the job at once. Only with a known pid, so that a probe can also clear it again.
            if event.startsBackgroundJob, session.claudePid != nil,
               event.eventName.lowercased() == "posttooluse" {
                session.hasBackgroundJob = true
            }
            switch session.state {
            case .toolPending, .needsApproval:
                if session.pendingToolCount == 0 {
                    Self.set(&session, to: .working, now: now)
                    Self.clearTool(&session)
                }
            case .idle, .yourTurn:
                Self.set(&session, to: .working, now: now)
                Self.clearTool(&session)
            case .working:
                break
            }

        case .permissionRequest:
            if let summary = event.toolSummary { session.pendingTool = summary }
            if session.state != .needsApproval { Self.set(&session, to: .needsApproval, now: now) }
            session.approvalDeadline = nil

        case .notification:
            switch event.notificationType {
            case "permission_prompt", "elicitation_dialog":
                if session.state != .needsApproval { Self.set(&session, to: .needsApproval, now: now) }
                session.approvalDeadline = nil
            case "idle_prompt":
                if session.state != .yourTurn, session.state != .needsApproval {
                    Self.set(&session, to: .yourTurn, now: now)
                    Self.clearTool(&session)
                }
            default:
                break
            }

        case .stop:
            if let start = session.turnStartedAt {
                turnDurations.append(now.timeIntervalSince(start))
                turnDurations.removeFirst(max(0, turnDurations.count - TurnEstimator.historyLimit))
            }
            Self.set(&session, to: .yourTurn, now: now)
            Self.clearTool(&session)

        case .sessionEnd, .unknown:
            break
        }

        // Time spent waiting for the user says nothing about how long Claude needs.
        if session.state.needsAttention { session.turnStartedAt = nil }
        if session.state == .yourTurn { session.plan = nil }

        // A closed row comes back on a new prompt or when the session starts to need the user.
        if kind == .userPromptSubmit || kind == .permissionRequest
            || (previous != session.state && session.state.needsAttention) {
            session.dismissedAt = nil
        }
        if kind == .userPromptSubmit { session.pausedAt = nil }
        sessions[session.id] = session
        guard previous != session.state, session.pausedAt == nil else { return [] }
        return [StateTransition(sessionId: session.id, from: previous, to: session.state, session: session)]
    }

    /// Advances timers. Call about once per second.
    @discardableResult
    public mutating func tick(now: Date = Date()) -> [StateTransition] {
        var transitions: [StateTransition] = []
        for id in sessions.keys.sorted() {
            guard var session = sessions[id], session.pausedAt == nil else { continue }
            let idleFor = now.timeIntervalSince(session.lastEventAt)

            let expired: Bool
            if session.hasBackgroundJob {
                expired = false // a job is still running for this chat
            } else if session.state.needsAttention {
                // Waiting for the user: keep it until they act (or the optional timeout).
                expired = session.state == .yourTurn && config.yourTurnTimeout.map { idleFor >= $0 } == true
            } else if session.state == .idle {
                expired = idleFor >= config.idleTimeout
            } else {
                expired = idleFor >= config.staleTimeout
            }
            if expired {
                sessions[id] = nil
                transitions.append(StateTransition(sessionId: id, from: session.state, to: .idle, session: nil))
                continue
            }

            if session.state == .toolPending, let deadline = session.approvalDeadline, now >= deadline {
                session.state = .needsApproval // stateSince stays at PreToolUse
                session.approvalDeadline = nil
                session.turnStartedAt = nil
                session.dismissedAt = nil
                sessions[id] = session
                transitions.append(StateTransition(sessionId: id, from: .toolPending, to: .needsApproval, session: session))
            }
        }
        return transitions
    }

    /// VS Code's Dock badge appeared: mark the most recently active running session as waiting.
    @discardableResult
    public mutating func dockBadgeAppeared(now: Date = Date()) -> [StateTransition] {
        let candidate = sessions.values
            .filter { $0.state == .working || $0.state == .toolPending }
            .max { $0.lastEventAt < $1.lastEventAt }
        guard var session = candidate else { return [] }
        let previous = session.state
        if previous != .toolPending { session.stateSince = now }
        session.state = .needsApproval
        session.approvalDeadline = nil
        session.turnStartedAt = nil
        session.dismissedAt = nil
        sessions[session.id] = session
        return [StateTransition(sessionId: session.id, from: previous, to: .needsApproval, session: session)]
    }

    /// Closes a session's row without forgetting the session: ongoing work does not bring it
    /// back, but a new prompt or a new need for the user does. Returns a transition without a
    /// session, like `remove`, so notifications and reminders are cleared.
    @discardableResult
    public mutating func dismiss(sessionId: String, now: Date = Date()) -> StateTransition? {
        guard let session = sessions[sessionId], session.dismissedAt == nil else { return nil }
        sessions[sessionId]?.dismissedAt = now
        return StateTransition(sessionId: sessionId, from: session.state, to: .idle, session: nil)
    }

    /// Removes a session (e.g. from a context menu). Returns the transition if it existed.
    @discardableResult
    public mutating func remove(sessionId: String) -> StateTransition? {
        guard let session = sessions.removeValue(forKey: sessionId) else { return nil }
        return StateTransition(sessionId: sessionId, from: session.state, to: .idle, session: nil)
    }

    /// Sessions whose `claude` process is known: (session id, pid).
    public var sessionPids: [(id: String, pid: Int32)] {
        sessions.values.compactMap { s in s.claudePid.map { (s.id, $0) } }.sorted { $0.id < $1.id }
    }

    /// Updates the background-job flag. Returns true if it changed.
    @discardableResult
    public mutating func setBackgroundJob(_ running: Bool, for sessionId: String, now: Date = Date()) -> Bool {
        guard var session = sessions[sessionId], session.hasBackgroundJob != running else { return false }
        session.hasBackgroundJob = running
        // The job just ended: the chat counts as quiet from now on, not from the last hook event.
        if !running { session.lastEventAt = now }
        sessions[sessionId] = session
        return true
    }

    /// Takes the result of looking at the `claude` process. While a tool is running its own shell looks
    /// like a job, so then only "no shell at all" is believed. Returns true if the flag changed.
    @discardableResult
    public mutating func applyJobProbe(_ running: Bool, for sessionId: String, now: Date = Date()) -> Bool {
        guard let state = sessions[sessionId]?.state else { return false }
        if running, state == .toolPending || state == .needsApproval { return false }
        return setBackgroundJob(running, for: sessionId, now: now)
    }

    /// Forgets a pid that no longer belongs to a `claude` process.
    public mutating func clearPid(for sessionId: String) {
        sessions[sessionId]?.claudePid = nil
        sessions[sessionId]?.hasBackgroundJob = false
    }

    /// Sets the chat name read from the transcript. Returns true if it changed.
    @discardableResult
    public mutating func setTitle(_ title: String?, for sessionId: String) -> Bool {
        guard var session = sessions[sessionId], session.title != title else { return false }
        session.title = title
        sessions[sessionId] = session
        return true
    }

    // MARK: - Helpers

    private static func set(_ session: inout Session, to state: AgentState, now: Date) {
        guard session.state != state else { return }
        session.state = state
        session.stateSince = now
    }

    private static func clearTool(_ session: inout Session) {
        session.pendingTool = nil
        session.approvalDeadline = nil
        session.pendingToolCount = 0
    }
}
