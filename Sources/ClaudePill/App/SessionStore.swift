import ClaudePillCore
import Foundation
import Observation

/// Observable wrapper around `StateMachine` that drives timers and publishes transitions.
@MainActor
@Observable
final class SessionStore {
    private(set) var machine: StateMachine
    /// Updated every second so elapsed-time labels refresh.
    private(set) var now = Date()

    @ObservationIgnored var onTransitions: (([StateTransition]) -> Void)?
    @ObservationIgnored var onTick: ((Date) -> Void)?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let titleReader = TranscriptTitleReader()
    @ObservationIgnored private var ticks = 0
    let groups: GroupStore
    /// Seconds between background-job checks.
    static let backgroundJobInterval = 5

    init(settings: AppSettings) {
        self.settings = settings
        groups = GroupStore(defaults: settings.defaults)
        machine = StateMachine(config: settings.stateMachineConfig, turnDurations: settings.turnDurations)
        machine.restore(settings.pausedSessions)
    }

    var sessions: [Session] { machine.orderedSessions }
    var attentionSessions: [Session] { machine.attentionSessions }
    var aggregateState: AgentState { machine.aggregateState }

    /// Sessions in the groups the card shows.
    var shownSessions: [Session] { sessions.filter { groups.shows($0.id) } }

    /// Menu toggle for grouping; sorts the chats that are already open.
    func setGrouping(_ on: Bool) {
        groups.isEnabled = on
        for session in machine.sessions.values { classify(session.id) }
    }

    private func classify(_ sessionId: String) {
        guard let session = machine.sessions[sessionId], let title = session.title else { return }
        groups.classifyIfNeeded(sessionId: sessionId, title: title, project: session.projectName)
    }

    func minutesLeft(for session: Session) -> Int? { machine.minutesLeft(for: session, now: now) }

    func start() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common) // keep ticking while menus are open
        self.timer = timer
    }

    func ingest(_ event: HookEvent) {
        syncConfig()
        now = Date()
        let transitions = machine.handle(event, now: now)
        if event.kind == .stop { settings.turnDurations = machine.turnDurations }
        publish(transitions)
        for transition in transitions where transition.session == nil {
            if let path = event.transcriptPath { Task { await titleReader.forget(transcriptPath: path) } }
        }
        refreshTitle(sessionId: event.sessionId)
        savePaused() // a new prompt takes a session out of the pause list
    }

    /// Reads the chat name in the background; titles change when a chat is renamed.
    private func refreshTitle(sessionId: String) {
        guard let path = machine.sessions[sessionId]?.transcriptPath else { return }
        let reader = titleReader
        Task { [weak self] in
            let title = await reader.title(transcriptPath: path)
            guard let self, let title else { return }
            self.machine.setTitle(title, for: sessionId)
            self.classify(sessionId)
        }
    }

    /// Previews: marks a session as having a background job.
    func debugSetBackgroundJob(_ running: Bool, for sessionId: String) {
        machine.setBackgroundJob(running, for: sessionId, now: now)
    }

    /// Previews: earlier answer lengths to estimate from.
    func debugSetHistory(_ durations: [TimeInterval]) {
        machine = StateMachine(config: settings.stateMachineConfig, turnDurations: durations)
    }

    /// Previews: sets a chat name directly.
    func debugSetTitle(_ title: String, for sessionId: String) {
        machine.setTitle(title, for: sessionId)
    }

    var pausedSessions: [Session] { machine.pausedSessions }

    /// Puts a session in the pause list.
    func pause(_ sessionId: String) {
        now = Date()
        if let transition = machine.pause(sessionId: sessionId, now: now) { publish([transition]) }
        savePaused()
    }

    func resume(_ sessionId: String) {
        now = Date()
        machine.resume(sessionId: sessionId, now: now)
        savePaused()
    }

    private func savePaused() {
        let paused = machine.pausedSnapshot
        if paused != settings.pausedSessions { settings.pausedSessions = paused }
    }

    /// × on a session row: hides it until it needs the user again.
    func dismiss(_ sessionId: String) {
        now = Date()
        if let transition = machine.dismiss(sessionId: sessionId, now: now) { publish([transition]) }
    }

    func remove(_ sessionId: String) {
        if let transition = machine.remove(sessionId: sessionId) { publish([transition]) }
        savePaused()
    }

    /// Previews/debug: pretend `seconds` have passed (runs timers).
    func debugAdvance(by seconds: TimeInterval) {
        now = Date().addingTimeInterval(seconds)
        publish(machine.tick(now: now))
    }

    /// JSON snapshot for `GET /state` (debugging, local only). Tool details are omitted.
    func stateJSON() -> String {
        let sessions = machine.orderedSessions.map { s -> [String: Any] in
            ["id": s.id, "project": s.projectName, "title": s.title ?? NSNull(), "state": "\(s.state)",
             "tool": s.pendingTool?.name ?? NSNull(), "backgroundJob": s.hasBackgroundJob,
             "pidKnown": s.claudePid != nil, "since": Int(now.timeIntervalSince(s.stateSince)),
             "step": s.visiblePlan?.current ?? NSNull(), "steps": s.visiblePlan?.total ?? NSNull(),
             "minutesLeft": minutesLeft(for: s) ?? NSNull()]
        }
        let object: [String: Any] = ["aggregate": "\(machine.aggregateState.displayState)", "sessions": sessions]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func tick() {
        syncConfig()
        now = Date()
        publish(machine.tick(now: now))
        ticks += 1
        if ticks % Self.backgroundJobInterval == 0 { refreshBackgroundJobs() }
        onTick?(now)
    }

    /// Looks at each session's `claude` process for shells that outlive Claude's turn.
    private func refreshBackgroundJobs() {
        for (id, pid) in machine.sessionPids {
            guard let state = machine.sessions[id]?.state else { continue }
            guard state == .yourTurn || state == .idle else {
                // While Claude works, its foreground commands look the same: don't guess.
                machine.setBackgroundJob(false, for: id, now: now)
                continue
            }
            switch ProcessInspector.inspect(claudePid: pid) {
            case .gone: machine.clearPid(for: id)
            case .running(let job): machine.setBackgroundJob(job, for: id, now: now)
            }
        }
    }

    private func syncConfig() {
        let config = settings.stateMachineConfig
        if machine.config != config { machine.config = config }
    }

    private func publish(_ transitions: [StateTransition]) {
        guard !transitions.isEmpty else { return }
        onTransitions?(transitions)
    }
}
