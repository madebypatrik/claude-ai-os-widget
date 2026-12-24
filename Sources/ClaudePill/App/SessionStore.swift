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
    @ObservationIgnored private var saveScheduled = false
    @ObservationIgnored private var ticks = 0
    /// Seconds between looks for background jobs.
    static let jobCheckInterval = 5

    init(settings: AppSettings) {
        self.settings = settings
        machine = StateMachine(config: settings.stateMachineConfig)
    }

    /// Brings back the sessions from before the app restarted. Chats whose Claude Code process
    /// has ended are left out; without process files, everything is kept and timers clean up.
    func restore() {
        guard var snapshot = SessionPersistence.load() else { return }
        for index in snapshot.sessions.indices { // side chats may have been moved while we were off
            let id = snapshot.sessions[index].id
            guard let desktopId = DesktopSessions.desktopId(forCLISession: id) else { continue }
            snapshot.sessions[index].desktopId = desktopId
            snapshot.sessions[index].parentDesktopId = DesktopSessions.parentDesktopId(forCLISession: id)
        }
        let live = ClaudeProcesses.liveSessionIds()
        machine.restore(snapshot) { id in live?.contains(id) ?? true }
        now = Date()
    }

    var sessions: [Session] { machine.orderedSessions }
    var sessionGroups: [SessionGroup] { machine.sessionGroups }
    var attentionSessions: [Session] { machine.attentionSessions }
    var aggregateState: AgentState { machine.aggregateState }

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
        var event = event
        // The desktop app's title first (it is the only one side sessions have, and it follows
        // renames in the app), then the title line in the transcript (terminal, Cursor, VS Code).
        event.title = DesktopSessions.title(forCLISession: event.sessionId)
            ?? event.transcriptPath.flatMap(TranscriptTitleReader.title(atPath:))
        event.desktopId = DesktopSessions.desktopId(forCLISession: event.sessionId)
        event.parentDesktopId = DesktopSessions.parentDesktopId(forCLISession: event.sessionId)
        publish(machine.handle(event, now: now))
        scheduleSave()
    }

    func markDone(_ sessionId: String) {
        if let transition = machine.markDone(sessionId: sessionId) { publish([transition]) }
        scheduleSave()
    }

    var pausedSessions: [Session] { machine.pausedSessions }

    func pause(_ sessionId: String) {
        now = Date()
        if let transition = machine.pause(sessionId: sessionId, now: now) { publish([transition]) }
        scheduleSave()
    }

    func resume(_ sessionId: String) {
        now = Date()
        machine.resume(sessionId: sessionId, now: now)
        scheduleSave()
    }

    /// Previews only.
    func setBackgroundJobForPreview(_ sessionId: String) { machine.applyJobProbe(true, for: sessionId, now: now) }

    func remove(_ sessionId: String) {
        if let transition = machine.remove(sessionId: sessionId) { publish([transition]) }
        scheduleSave()
    }

    /// Previews only: a chat with a made-up title and parent. Never saved.
    func ingestForPreview(_ name: String, id: String, title: String, parent: String?) {
        var event = HookEvent(eventName: name, sessionId: id, cwd: "/Users/dev/projects/my-app", title: title)
        event.desktopId = id
        event.parentDesktopId = parent
        machine.handle(event, now: now)
    }

    /// Previews/debug: pretend `seconds` have passed (runs timers).
    func debugAdvance(by seconds: TimeInterval) {
        now = Date().addingTimeInterval(seconds)
        publish(machine.tick(now: now))
    }

    /// JSON snapshot for `GET /state` (debugging, local only). Tool details are omitted.
    func stateJSON() -> String {
        let parents = Dictionary(uniqueKeysWithValues: machine.sessionGroups.flatMap { group in
            group.children.map { ($0.id, group.parent.id) }
        })
        let sessions = machine.orderedSessions.map { s -> [String: Any] in
            ["id": s.id, "project": s.projectName, "title": s.title ?? NSNull(), "state": "\(s.state)",
             "parent": parents[s.id] ?? NSNull(), "backgroundJob": s.hasBackgroundJob,
             "tool": s.pendingTool?.name ?? NSNull(), "since": Int(now.timeIntervalSince(s.stateSince))]
        }
        let object: [String: Any] = ["aggregate": "\(machine.aggregateState.displayState)", "sessions": sessions,
                                     "paused": machine.pausedSessions.map(\.id)]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func tick() {
        syncConfig()
        now = Date()
        let transitions = machine.tick(now: now)
        publish(transitions)
        if !transitions.isEmpty { scheduleSave() }
        ticks += 1
        if ticks % Self.jobCheckInterval == 0 { refreshBackgroundJobs() }
        onTick?(now)
    }

    /// A chat whose turn is over can still have a command running (`run_in_background`).
    private func refreshBackgroundJobs() {
        guard !machine.sessions.isEmpty else { return }
        let pids = ClaudeProcesses.livePids() ?? [:]
        for id in machine.sessions.keys {
            let running = pids[id].map(ProcessInspector.hasBackgroundJob(claudePid:)) ?? false
            if machine.sessions[id]?.hasBackgroundJob != running { machine.applyJobProbe(running, for: id, now: now) }
        }
    }

    /// Events can come in bursts (parallel tool calls), so writes are batched.
    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.saveScheduled = false
                SessionPersistence.save(self.machine.snapshot)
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
