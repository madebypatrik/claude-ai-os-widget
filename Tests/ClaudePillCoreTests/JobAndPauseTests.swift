@testable import ClaudePillCore
import XCTest

final class JobAndPauseTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func event(_ name: String, session: String = "s1") -> HookEvent {
        HookEvent(eventName: name, sessionId: session, cwd: "/Users/dev/projects/my-app")
    }

    private func bash(_ name: String, background: Bool) -> HookEvent {
        HookEvent(eventName: name, sessionId: "s1", toolName: "Bash",
                  toolInput: .object(["command": .string("sleep 60"), "run_in_background": .bool(background)]))
    }

    // MARK: - Detector

    func testOnlyToolShellsCountAsJobs() {
        let shell = ["/bin/zsh", "-c", "source /Users/dev/.claude/shell-snapshots/snapshot-zsh-1.sh && npm test"]
        let others = [["node", "server.js", "--mcp"], ["/bin/sh", "-c", "/Users/dev/.claudepill/report.sh"]]
        XCTAssertTrue(BackgroundJobDetector.hasBackgroundJob(childArguments: others + [shell]))
        XCTAssertFalse(BackgroundJobDetector.hasBackgroundJob(childArguments: others))
    }

    func testParseProcArgs() {
        var argc = Int32(3)
        var data = Data(bytes: &argc, count: 4)
        data += Data("/bin/bash\0\0\0\0/bin/bash\0-c\0echo hi\0PATH=/usr/bin\0".utf8)
        XCTAssertEqual(BackgroundJobDetector.parseProcArgs(data), ["/bin/bash", "-c", "echo hi"])
        XCTAssertEqual(BackgroundJobDetector.parseProcArgs(Data()), [])
    }

    // MARK: - Jobs

    func testBackgroundBashShowsAtOnceButForegroundDoesNot() {
        var machine = StateMachine()
        machine.handle(bash("PreToolUse", background: false), now: t0)
        XCTAssertFalse(machine.applyJobProbe(true, for: "s1", now: t0), "the command's own shell is no job")
        machine.handle(bash("PostToolUse", background: false), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.hasBackgroundJob, false)
        machine.handle(bash("PreToolUse", background: true), now: t0)
        machine.handle(bash("PostToolUse", background: true), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.hasBackgroundJob, true)
    }

    func testRunningJobKeepsSessionAlive() {
        var machine = StateMachine(config: StateMachineConfig(yourTurnTimeout: 60))
        machine.handle(event("Stop"), now: t0)
        machine.applyJobProbe(true, for: "s1", now: t0)
        machine.tick(now: at(120))
        XCTAssertNotNil(machine.sessions["s1"])
        machine.applyJobProbe(false, for: "s1", now: at(120)) // quiet from now on
        machine.tick(now: at(150))
        XCTAssertNotNil(machine.sessions["s1"])
        machine.tick(now: at(181))
        XCTAssertNil(machine.sessions["s1"])
    }

    func testFinishedChatWithARunningJobShowsAsWorking() {
        var machine = StateMachine()
        machine.handle(event("Stop"), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.shownState, .yourTurn)
        machine.applyJobProbe(true, for: "s1", now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.shownState, .working)
        machine.handle(event("PermissionRequest"), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.shownState, .needsApproval, "a request always shows")
    }

    // MARK: - Pausing

    func testPausedSessionLeavesTheListStaysSilentAndNeverExpires() {
        var machine = StateMachine()
        machine.handle(event("UserPromptSubmit"), now: t0)
        machine.handle(event("UserPromptSubmit", session: "s2"), now: t0)
        machine.pause(sessionId: "s1", now: at(1))
        XCTAssertEqual(machine.orderedSessions.map(\.id), ["s2"])
        XCTAssertEqual(machine.handle(event("Stop"), now: at(2)), [], "no notification")
        XCTAssertEqual(machine.attentionSessions, [])
        XCTAssertEqual(machine.aggregateState, .working)
        machine.tick(now: at(7 * 86400))
        XCTAssertEqual(machine.pausedSessions.map(\.id), ["s1"])
    }

    func testResumeAndNewPromptBringASessionBack() {
        var machine = StateMachine()
        machine.handle(event("Stop"), now: t0)
        machine.pause(sessionId: "s1", now: at(1))
        machine.resume(sessionId: "s1", now: at(2))
        XCTAssertEqual(machine.orderedSessions.map(\.id), ["s1"])
        machine.pause(sessionId: "s1", now: at(3))
        machine.handle(event("UserPromptSubmit"), now: at(4))
        XCTAssertEqual(machine.orderedSessions.map(\.id), ["s1"])
        XCTAssertEqual(machine.pausedSessions, [])
    }

    func testPausedSessionOutlivesItsProcessAndARestart() throws {
        var machine = StateMachine()
        machine.handle(event("UserPromptSubmit"), now: t0)
        machine.pause(sessionId: "s1", now: at(1))
        let data = try JSONEncoder().encode(machine.snapshot)
        machine.handle(event("SessionEnd"), now: at(2))
        XCTAssertEqual(machine.pausedSessions.map(\.state), [.idle])

        var restarted = StateMachine()
        restarted.restore(try JSONDecoder().decode(StateMachine.Snapshot.self, from: data)) { _ in false }
        XCTAssertEqual(restarted.pausedSessions.map(\.id), ["s1"])
        XCTAssertEqual(restarted.pausedSessions.map(\.state), [.idle])
    }

    func testListSavedByAnOlderVersionStillLoads() throws {
        var machine = StateMachine()
        machine.handle(event("Stop"), now: t0)
        let text = String(decoding: try JSONEncoder().encode(machine.snapshot), as: UTF8.self)
        XCTAssertFalse(text.contains("backgroundJob"), "absent keys are what older files look like")
        XCTAssertNoThrow(try JSONDecoder().decode(StateMachine.Snapshot.self, from: Data(text.utf8)))
    }
}
