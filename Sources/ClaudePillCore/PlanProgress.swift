import Foundation

/// How far Claude has come in the task list of the current turn. Only step states are kept,
/// never the text of a step.
public struct PlanProgress: Sendable, Equatable {
    enum Step: Sendable, Equatable { case pending, inProgress, completed }

    /// A call to the Claude app's task list tool.
    public struct Update: Sendable, Equatable {
        /// The whole new list, when the call replaces it.
        var steps: [Step]?
        /// Completes the current step and starts the next one.
        var advance = false
        /// 1-based step numbers.
        var done: [Int] = []
        var start: Int?
    }

    static let toolName = "mcp__ccd_turn__update_plan"

    private(set) var steps: [Step] = []

    public var total: Int { steps.count }

    /// 1-based number of the step being worked on, for "steg 2/5".
    public var current: Int {
        if let index = steps.firstIndex(of: .inProgress) { return index + 1 }
        return min(steps.filter { $0 == .completed }.count + 1, max(total, 1))
    }

    public init() {}

    public mutating func apply(_ update: Update) {
        if let steps = update.steps { self.steps = steps }
        for number in update.done where steps.indices.contains(number - 1) { steps[number - 1] = .completed }
        if update.advance {
            for index in steps.indices where steps[index] == .inProgress { steps[index] = .completed }
            if let next = steps.firstIndex(of: .pending) { steps[next] = .inProgress }
        }
        if let start = update.start, steps.indices.contains(start - 1) {
            for index in steps.indices where steps[index] == .inProgress { steps[index] = .pending }
            steps[start - 1] = .inProgress
        }
    }
}

extension HookEvent {
    /// The task list change in this tool call, or nil if it is another tool.
    public var planUpdate: PlanProgress.Update? {
        guard toolName == PlanProgress.toolName, case .object(let input)? = toolInput else { return nil }
        var update = PlanProgress.Update()
        if case .array(let items)? = input["items"] {
            update.steps = items.map { item in
                guard case .object(let fields) = item else { return .pending }
                switch fields["status"]?.stringValue {
                case "completed": return .completed
                case "in_progress": return .inProgress
                default: return .pending
                }
            }
        }
        update.advance = input["advance"] == .bool(true)
        if case .array(let numbers)? = input["done"] {
            update.done = numbers.compactMap { $0.doubleValue.flatMap(Int.init(exactly:)) }
        }
        update.start = input["start"]?.doubleValue.flatMap(Int.init(exactly:))
        return update
    }
}
