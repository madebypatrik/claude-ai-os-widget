import ClaudePillCore
import Foundation
import Observation

/// Project groups: which one each session is in and which ones the card shows.
@MainActor
@Observable
final class GroupStore {
    private enum Key {
        static let enabled = "groupingEnabled"
        static let assignments = "groupAssignments"
        static let hidden = "hiddenGroups"
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Off by default: it sends chat titles and folder names to Claude.
    var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Key.enabled) } }
    private(set) var groups: [SessionGroup]
    private(set) var assignments: GroupAssignments
    private(set) var hidden: Set<String> { didSet { defaults.set(Array(hidden), forKey: Key.hidden) } }

    @ObservationIgnored private var queue: [(id: String, title: String, project: String)] = []
    /// Asked in this run, so a failed call is not repeated on every hook event.
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var isAsking = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Key.enabled)
        hidden = Set(defaults.stringArray(forKey: Key.hidden) ?? [])
        assignments = defaults.data(forKey: Key.assignments)
            .flatMap { try? JSONDecoder().decode(GroupAssignments.self, from: $0) } ?? GroupAssignments()
        let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claudepill/groups.json")
        groups = SessionGroup.load(try? Data(contentsOf: file))
    }

    var names: [String] { groups.map(\.name) + [SessionGroup.fallbackName] }

    func name(of sessionId: String) -> String {
        guard let group = assignments.group(for: sessionId), names.contains(group) else { return SessionGroup.fallbackName }
        return group
    }

    func shows(_ sessionId: String) -> Bool { !isEnabled || !hidden.contains(name(of: sessionId)) }

    func toggle(_ name: String) {
        if hidden.remove(name) == nil { hidden.insert(name) }
    }

    func showAll() { hidden = [] }

    /// Moves a session by hand; the model never changes it again.
    func move(_ sessionId: String, to name: String) { assign(name, to: sessionId, manual: true) }

    /// Asks once per chat, as soon as the chat has a name.
    func classifyIfNeeded(sessionId: String, title: String, project: String) {
        guard isEnabled, assignments.group(for: sessionId) == nil, asked.insert(sessionId).inserted else { return }
        queue.append((sessionId, title, project))
        askNext()
    }

    private func askNext() {
        guard !isAsking, !queue.isEmpty else { return }
        isAsking = true
        let next = queue.removeFirst()
        let groups = groups
        Task { [weak self] in
            let answer = await Task.detached(priority: .utility) {
                GroupClassifier.classify(title: next.title, project: next.project, groups: groups)
            }.value
            guard let self else { return }
            if let answer { self.assign(answer, to: next.id, manual: false) }
            self.isAsking = false
            self.askNext()
        }
    }

    private func assign(_ name: String, to sessionId: String, manual: Bool) {
        assignments.set(name, for: sessionId, manual: manual)
        defaults.set(try? JSONEncoder().encode(assignments), forKey: Key.assignments)
    }

    /// Previews: fixed groups without asking anyone.
    func debugSetUp(_ assigned: [String: String], hidden: Set<String>) {
        groups = SessionGroup.defaults
        isEnabled = true
        for (id, name) in assigned { assignments.set(name, for: id, manual: true) }
        self.hidden = hidden
    }
}
