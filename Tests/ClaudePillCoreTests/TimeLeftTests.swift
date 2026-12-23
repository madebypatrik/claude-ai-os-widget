import XCTest
@testable import ClaudePillCore

final class TimeLeftTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func event(_ name: String, tool: String? = nil, input: JSONValue? = nil) -> HookEvent {
        HookEvent(eventName: name, sessionId: "s1", cwd: "/Users/dev/projects/my-app", toolName: tool, toolInput: input)
    }

    private func planEvent(_ json: String) throws -> HookEvent {
        try HookEvent.decode(Data(#"""
        {"hook_event_name":"PreToolUse","session_id":"s1","tool_name":"mcp__ccd_turn__update_plan","tool_input":\#(json)}
        """#.utf8))
    }

    // MARK: - Estimator

    func testBoundCoversMostComparableTurns() {
        // 20 turns of 100, 110 … 290 s. After 60 s, 80 % have at most 200 s left: rounds up to 5 min.
        let history = (0..<20).map { TimeInterval(100 + $0 * 10) }
        XCTAssertEqual(TurnEstimator.minutesLeft(elapsed: 60, history: history), 5)
    }

    func testNoEstimateEarlyInTheTurn() {
        let history = [TimeInterval](repeating: 100, count: 50)
        XCTAssertNil(TurnEstimator.minutesLeft(elapsed: 29, history: history))
        XCTAssertEqual(TurnEstimator.minutesLeft(elapsed: 30, history: history), 2)
    }

    func testNoEstimateWithTooFewLongerTurns() {
        let short = [TimeInterval](repeating: 40, count: 200)
        let long = [TimeInterval](repeating: 120, count: 14)
        XCTAssertNil(TurnEstimator.minutesLeft(elapsed: 60, history: short + long))
        XCTAssertEqual(TurnEstimator.minutesLeft(elapsed: 60, history: short + long + [120]), 1)
        XCTAssertNil(TurnEstimator.minutesLeft(elapsed: 60, history: []))
    }

    func testNoEstimateAboveLongestBound() {
        let history = [TimeInterval](repeating: 3600, count: 50)
        XCTAssertNil(TurnEstimator.minutesLeft(elapsed: 60, history: history))
    }

    // MARK: - Turn lengths

    func testTurnLengthSpansToolCalls() {
        var machine = StateMachine()
        machine.handle(event("UserPromptSubmit"), now: t0)
        machine.handle(event("PreToolUse", tool: "Read"), now: at(10))
        machine.handle(event("PostToolUse", tool: "Read"), now: at(20))
        machine.handle(event("Stop"), now: at(90))
        XCTAssertEqual(machine.turnDurations, [90])
        machine.handle(event("Stop"), now: at(95))
        XCTAssertEqual(machine.turnDurations, [90], "one turn is counted once")
    }

    func testTurnThatWaitedForTheUserIsNotCounted() {
        let history = [TimeInterval](repeating: 100, count: 20)
        var machine = StateMachine(turnDurations: history)
        machine.handle(event("UserPromptSubmit"), now: t0)
        machine.handle(event("PermissionRequest", tool: "Bash"), now: at(10))
        XCTAssertNil(machine.minutesLeft(for: machine.sessions["s1"]!, now: at(60)))
        machine.handle(event("PostToolUse", tool: "Bash"), now: at(40))
        XCTAssertEqual(machine.sessions["s1"]?.state, .working)
        XCTAssertNil(machine.minutesLeft(for: machine.sessions["s1"]!, now: at(60)))
        machine.handle(event("Stop"), now: at(90))
        XCTAssertEqual(machine.turnDurations, history)
    }

    func testPromptDuringWorkMakesTheStartUnclear() {
        var machine = StateMachine()
        machine.handle(event("UserPromptSubmit"), now: t0)
        machine.handle(event("UserPromptSubmit"), now: at(50))
        machine.handle(event("Stop"), now: at(60))
        XCTAssertEqual(machine.turnDurations, [])
        machine.handle(event("UserPromptSubmit"), now: at(100))
        machine.handle(event("Stop"), now: at(145))
        XCTAssertEqual(machine.turnDurations, [45])
    }

    func testHistoryKeepsOnlyTheLatestTurns() {
        var machine = StateMachine(turnDurations: [TimeInterval](repeating: 1, count: 400))
        XCTAssertEqual(machine.turnDurations.count, 300)
        machine.handle(event("UserPromptSubmit"), now: t0)
        machine.handle(event("Stop"), now: at(42))
        XCTAssertEqual(machine.turnDurations.count, 300)
        XCTAssertEqual(machine.turnDurations.last, 42)
    }

    func testEstimateOnlyWhileWorking() {
        var machine = StateMachine(turnDurations: [TimeInterval](repeating: 100, count: 20))
        machine.handle(event("UserPromptSubmit"), now: t0)
        machine.handle(event("PreToolUse", tool: "Read"), now: at(35))
        XCTAssertEqual(machine.minutesLeft(for: machine.sessions["s1"]!, now: at(40)), 2)
        machine.handle(event("Stop"), now: at(50))
        XCTAssertNil(machine.minutesLeft(for: machine.sessions["s1"]!, now: at(60)))
    }

    // MARK: - Plan steps

    func testPlanFollowsTheTaskList() throws {
        var machine = StateMachine()
        machine.handle(event("UserPromptSubmit"), now: t0)
        XCTAssertNil(machine.sessions["s1"]?.visiblePlan)

        machine.handle(try planEvent(#"{"items":[{"content":"a","status":"in_progress"},{"content":"b","status":"pending"},{"content":"c","status":"pending"},{"content":"d","status":"pending"}]}"#), now: at(1))
        XCTAssertEqual(machine.sessions["s1"]?.visiblePlan?.current, 1)
        XCTAssertEqual(machine.sessions["s1"]?.visiblePlan?.total, 4)

        machine.handle(try planEvent(#"{"advance":true}"#), now: at(2))
        XCTAssertEqual(machine.sessions["s1"]?.visiblePlan?.current, 2)

        machine.handle(try planEvent(#"{"done":[2,3],"start":4}"#), now: at(3))
        XCTAssertEqual(machine.sessions["s1"]?.visiblePlan?.current, 4)

        machine.handle(try planEvent(#"{"advance":true}"#), now: at(4))
        XCTAssertEqual(machine.sessions["s1"]?.visiblePlan?.current, 4, "all done stays at the last step")

        machine.handle(event("Stop"), now: at(5))
        XCTAssertNil(machine.sessions["s1"]?.plan)
    }

    func testPlanToleratesOddInput() throws {
        var plan = PlanProgress()
        plan.apply(try XCTUnwrap(planEvent(#"{"advance":true,"done":[0,9,1.5,"x"],"start":7}"#).planUpdate))
        XCTAssertEqual(plan.total, 0)
        XCTAssertEqual(plan.current, 1)
        XCTAssertNil(event("PreToolUse", tool: "Bash", input: .object(["advance": .bool(true)])).planUpdate)
    }

    func testSingleStepPlanIsNotShown() throws {
        var machine = StateMachine()
        machine.handle(event("UserPromptSubmit"), now: t0)
        machine.handle(try planEvent(#"{"items":[{"content":"a","status":"in_progress"}]}"#), now: at(1))
        XCTAssertNil(machine.sessions["s1"]?.visiblePlan)
    }
}
