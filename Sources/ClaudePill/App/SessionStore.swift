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

    init(settings: AppSettings) {
        self.settings = settings
        machine = StateMachine(config: settings.stateMachineConfig)
    }

    /// Brings back the sessions from before the app restarted. Chats whose Claude Code process
    /// has ended are left out; without process files, everything is kept and timers clean up.
    func restore() {
        guard let snapshot = SessionPersistence.load() else { return }
        let live = ClaudeProcesses.liveSessionIds()
        machine.restore(snapshot) { id in live?.contains(id) ?? true }
        now = Date()
    }

    var sessions: [Session] { machine.orderedSessions }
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
        publish(machine.handle(event, now: now))
        scheduleSave()
    }

    func markDone(_ sessionId: String) {
        if let transition = machine.markDone(sessionId: sessionId) { publish([transition]) }
        scheduleSave()
    }

    func remove(_ sessionId: String) {
        if let transition = machine.remove(sessionId: sessionId) { publish([transition]) }
        scheduleSave()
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
             "tool": s.pendingTool?.name ?? NSNull(), "since": Int(now.timeIntervalSince(s.stateSince))]
        }
        let object: [String: Any] = ["aggregate": "\(machine.aggregateState.displayState)", "sessions": sessions]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func tick() {
        syncConfig()
        now = Date()
        let transitions = machine.tick(now: now)
        publish(transitions)
        if !transitions.isEmpty { scheduleSave() }
        onTick?(now)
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
