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
    /// Sessions the user marked as done. Their events are ignored until the user writes in
    /// the chat again (UserPromptSubmit), so idle reminders don't bring them back.
    public private(set) var dismissed: Set<String> = []

    public init(config: StateMachineConfig = StateMachineConfig()) {
        self.config = config
    }

    // MARK: - Queries

    /// Most urgent displayed state across sessions (`needsApproval` > `yourTurn` > `working` > `idle`).
    public var aggregateState: AgentState {
        activeSessions.map(\.state.displayState).max() ?? .idle
    }

    /// Sessions the user has not paused.
    private var activeSessions: [Session] { sessions.values.filter { $0.pausedAt == nil } }

    /// Sessions the user put aside, in the order they were paused.
    public var pausedSessions: [Session] {
        sessions.values.filter { $0.pausedAt != nil }
            .sorted { ($0.pausedAt!, $0.id) < ($1.pausedAt!, $1.id) }
    }

    /// Sessions sorted by urgency. Waiting sessions: longest wait first. Others keep a fixed
    /// order, since their `stateSince` resets on every tool call and would make rows swap places.
    public var orderedSessions: [Session] {
        activeSessions.sorted {
            if $0.state.displayState != $1.state.displayState {
                return $0.state.displayState > $1.state.displayState
            }
            if $0.state.needsAttention, $0.stateSince != $1.stateSince { return $0.stateSince < $1.stateSince }
            return $0.id < $1.id
        }
    }

    /// `orderedSessions` with side chats placed under the chat that started them.
    public var sessionGroups: [SessionGroup] { SessionGroup.groups(from: orderedSessions) }

    public var attentionSessions: [Session] { orderedSessions.filter { $0.state.needsAttention } }

    // MARK: - Events

    @discardableResult
    public mutating func handle(_ event: HookEvent, now: Date = Date()) -> [StateTransition] {
        let kind = event.kind
        guard kind != .unknown else {
            sessions[event.sessionId]?.lastEventAt = now
            return []
        }
        if kind == .sessionEnd {
            dismissed.remove(event.sessionId)
            if sessions[event.sessionId]?.pausedAt != nil {
                // Kept after its process ends: the user comes back to it later.
                settlePaused(event.sessionId)
                return []
            }
            return remove(sessionId: event.sessionId).map { [$0] } ?? []
        }
        if dismissed.contains(event.sessionId) {
            guard kind == .userPromptSubmit else { return [] }
            dismissed.remove(event.sessionId) // you are back in this chat
        }

        var session = sessions[event.sessionId]
            ?? Session(id: event.sessionId, cwd: event.cwd ?? "", stateSince: now, lastEventAt: now)
        if let cwd = event.cwd, !cwd.isEmpty, cwd != session.cwd {
            session.cwd = cwd
            session.projectName = Session.projectName(for: cwd)
        }
        if let title = event.title, !title.isEmpty { session.title = title }
        if let desktopId = event.desktopId {
            session.desktopId = desktopId
            session.parentDesktopId = event.parentDesktopId
        }
        session.lastEventAt = now
        let previous = session.state

        switch kind {
        case .sessionStart:
            break // registers the session as "Redo" (idle)

        case .userPromptSubmit:
            Self.set(&session, to: .working, now: now)
            Self.clearTool(&session)

        case .preToolUse:
            session.pendingToolCount += 1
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
            // Show the job at once; the next look at the process confirms or clears it.
            if event.startsBackgroundJob, event.eventName.lowercased() == "posttooluse" {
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
            Self.set(&session, to: .yourTurn, now: now)
            Self.clearTool(&session)

        case .sessionEnd, .unknown:
            break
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
            .filter { $0.pausedAt == nil && ($0.state == .working || $0.state == .toolPending) }
            .max { $0.lastEventAt < $1.lastEventAt }
        guard var session = candidate else { return [] }
        let previous = session.state
        if previous != .toolPending { session.stateSince = now }
        session.state = .needsApproval
        session.approvalDeadline = nil
        sessions[session.id] = session
        return [StateTransition(sessionId: session.id, from: previous, to: .needsApproval, session: session)]
    }

    // MARK: - Pausing

    /// Puts a session aside. Returns a transition without a session, like `remove`,
    /// so notifications and reminders are cleared.
    @discardableResult
    public mutating func pause(sessionId: String, now: Date = Date()) -> StateTransition? {
        guard let session = sessions[sessionId], session.pausedAt == nil else { return nil }
        sessions[sessionId]?.pausedAt = now
        return StateTransition(sessionId: sessionId, from: session.state, to: .idle, session: nil)
    }

    /// Brings a paused session back to the list.
    public mutating func resume(sessionId: String, now: Date = Date()) {
        guard sessions[sessionId]?.pausedAt != nil else { return }
        sessions[sessionId]?.pausedAt = nil
        sessions[sessionId]?.lastEventAt = now // the expiry timers start over
    }

    /// A paused chat whose process ended no longer works or waits for anything.
    private mutating func settlePaused(_ id: String) {
        guard var session = sessions[id] else { return }
        session.state = .idle
        session.hasBackgroundJob = false
        Self.clearTool(&session)
        sessions[id] = session
    }

    // MARK: - Background jobs

    /// Takes the result of looking at the chat's process. While a tool runs, its own shell looks
    /// like a job, so then only "no shell at all" is believed. Returns true if the flag changed.
    @discardableResult
    public mutating func applyJobProbe(_ running: Bool, for sessionId: String, now: Date = Date()) -> Bool {
        guard var session = sessions[sessionId], session.hasBackgroundJob != running else { return false }
        if running, session.state == .toolPending || session.state == .needsApproval { return false }
        session.hasBackgroundJob = running
        // The job just ended: the chat counts as quiet from now on, not from the last hook event.
        if !running { session.lastEventAt = now }
        sessions[sessionId] = session
        return true
    }

    // MARK: - Saving

    /// What survives an app restart: the sessions and the ones marked as done.
    public struct Snapshot: Codable, Equatable, Sendable {
        public var sessions: [Session]
        public var dismissed: [String]

        public init(sessions: [Session], dismissed: [String]) {
            self.sessions = sessions
            self.dismissed = dismissed
        }
    }

    public var snapshot: Snapshot {
        Snapshot(sessions: sessions.values.sorted { $0.id < $1.id }, dismissed: dismissed.sorted())
    }

    /// Restores a saved snapshot, keeping only the sessions `isAlive` accepts (e.g. whose
    /// Claude Code process still runs). Done marks follow their sessions.
    public mutating func restore(_ snapshot: Snapshot, isAlive: (String) -> Bool) {
        for session in snapshot.sessions {
            if isAlive(session.id) {
                sessions[session.id] = session
            } else if session.pausedAt != nil { // paused chats outlive their process
                sessions[session.id] = session
                settlePaused(session.id)
            }
        }
        dismissed = Set(snapshot.dismissed.filter(isAlive))
    }

    /// "Mark as done": removes the session and keeps it out until the user prompts it again.
    @discardableResult
    public mutating func markDone(sessionId: String) -> StateTransition? {
        dismissed.insert(sessionId)
        return remove(sessionId: sessionId)
    }

    /// Removes a session (e.g. from a context menu). Returns the transition if it existed.
    @discardableResult
    public mutating func remove(sessionId: String) -> StateTransition? {
        guard let session = sessions.removeValue(forKey: sessionId) else { return nil }
        return StateTransition(sessionId: sessionId, from: session.state, to: .idle, session: nil)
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
