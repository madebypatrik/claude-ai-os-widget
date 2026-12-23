import XCTest
@testable import ClaudePillCore

final class BackgroundJobTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: - Detector

    func testToolShellCounts() {
        let shell = ["/bin/bash", "-c", "source /Users/dev/.claude/shell-snapshots/snapshot-bash-1.sh 2>/dev/null || true && npm test"]
        XCTAssertTrue(BackgroundJobDetector.hasBackgroundJob(childArguments: [shell]))
    }

    func testMCPServersAndHooksDoNotCount() {
        let children = [
            ["/usr/local/bin/node", "server.js", "serve", "--mcp"],
            ["/Applications/Some.app/Contents/MacOS/mcp-server", "--app", "desktop"],
            ["/bin/sh", "-c", "/Users/dev/.claudepill/report.sh"],
        ]
        XCTAssertFalse(BackgroundJobDetector.hasBackgroundJob(childArguments: children))
        XCTAssertFalse(BackgroundJobDetector.hasBackgroundJob(childArguments: []))
    }

    func testClaudeExecutable() {
        XCTAssertTrue(BackgroundJobDetector.isClaudeExecutable("/Applications/Claude.app/Contents/MacOS/claude.app/Contents/MacOS/claude"))
        XCTAssertTrue(BackgroundJobDetector.isClaudeExecutable("/usr/local/bin/claude"))
        XCTAssertFalse(BackgroundJobDetector.isClaudeExecutable("/Applications/Claude.app/Contents/MacOS/Claude"))
        XCTAssertFalse(BackgroundJobDetector.isClaudeExecutable("/bin/bash"))
    }

    func testParseProcArgs() {
        var argc = Int32(3)
        var data = Data(bytes: &argc, count: 4)
        data += Data("/bin/bash\0\0\0\0".utf8)
        data += Data("/bin/bash\0-c\0echo hi\0".utf8)
        data += Data("PATH=/usr/bin\0".utf8) // environment follows; must be ignored
        XCTAssertEqual(BackgroundJobDetector.parseProcArgs(data), ["/bin/bash", "-c", "echo hi"])
        XCTAssertEqual(BackgroundJobDetector.parseProcArgs(Data()), [])
    }

    // MARK: - Event pid

    func testParsePid() {
        XCTAssertEqual(HookEvent.parsePid("4321"), 4321)
        XCTAssertEqual(HookEvent.parsePid(" 4321 "), 4321)
        XCTAssertNil(HookEvent.parsePid("0"))
        XCTAssertNil(HookEvent.parsePid("1"))
        XCTAssertNil(HookEvent.parsePid("abc"))
        XCTAssertNil(HookEvent.parsePid(nil))
    }

    // MARK: - State machine

    private func stoppedMachine(pid: Int32? = 4321) -> StateMachine {
        var machine = StateMachine(config: StateMachineConfig(yourTurnTimeout: 60))
        machine.handle(HookEvent(eventName: "Stop", sessionId: "s1", cwd: "/Users/dev/projects/my-app", claudePid: pid), now: t0)
        return machine
    }

    func testPidIsStoredAndKept() {
        var machine = stoppedMachine()
        XCTAssertEqual(machine.sessions["s1"]?.claudePid, 4321)
        machine.handle(HookEvent(eventName: "UserPromptSubmit", sessionId: "s1"), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.claudePid, 4321)
        XCTAssertEqual(machine.sessionPids.map(\.pid), [4321])
    }

    func testFlagStaysWhileClaudeWorks() {
        var machine = stoppedMachine()
        XCTAssertTrue(machine.setBackgroundJob(true, for: "s1", now: t0))
        XCTAssertFalse(machine.setBackgroundJob(true, for: "s1", now: t0))
        XCTAssertEqual(machine.sessions["s1"]?.showsBackgroundJob, true)
        machine.handle(HookEvent(eventName: "UserPromptSubmit", sessionId: "s1"), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.showsBackgroundJob, true)
    }

    private func bash(_ name: String, background: Bool) -> HookEvent {
        HookEvent(eventName: name, sessionId: "s1", toolName: "Bash",
                  toolInput: .object(["command": .string("sleep 60"), "run_in_background": .bool(background)]),
                  claudePid: 4321)
    }

    func testBackgroundBashShowsWhileClaudeWorks() {
        var machine = StateMachine()
        machine.handle(HookEvent(eventName: "UserPromptSubmit", sessionId: "s1"), now: t0)
        machine.handle(bash("PreToolUse", background: true), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.showsBackgroundJob, false)
        machine.handle(bash("PostToolUse", background: true), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.showsBackgroundJob, true)
    }

    func testForegroundOrFailedBashDoesNotSetFlag() {
        var machine = StateMachine()
        machine.handle(bash("PreToolUse", background: false), now: t0)
        machine.handle(bash("PostToolUse", background: false), now: t0)
        machine.handle(bash("PreToolUse", background: true), now: t0)
        machine.handle(bash("PostToolUseFailure", background: true), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.hasBackgroundJob, false)
    }

    func testProbeDuringToolOnlyBelievesNoShell() {
        var machine = StateMachine()
        machine.handle(bash("PreToolUse", background: false), now: t0)
        // The foreground command's own shell must not count as a job.
        XCTAssertFalse(machine.applyJobProbe(true, for: "s1", now: t0))
        XCTAssertEqual(machine.sessions["s1"]?.hasBackgroundJob, false)
        machine.setBackgroundJob(true, for: "s1", now: t0)
        XCTAssertTrue(machine.applyJobProbe(false, for: "s1", now: t0))
        XCTAssertEqual(machine.sessions["s1"]?.hasBackgroundJob, false)
    }

    func testProbeBetweenToolsFindsJob() {
        var machine = StateMachine()
        machine.handle(HookEvent(eventName: "UserPromptSubmit", sessionId: "s1", claudePid: 4321), now: t0)
        XCTAssertTrue(machine.applyJobProbe(true, for: "s1", now: t0))
    }

    func testRunningJobKeepsSessionAlive() {
        var machine = stoppedMachine()
        machine.setBackgroundJob(true, for: "s1", now: t0)
        machine.tick(now: t0.addingTimeInterval(120))
        XCTAssertNotNil(machine.sessions["s1"])

        // Job ends: the quiet period starts now, not at the last hook event.
        let end = t0.addingTimeInterval(120)
        machine.setBackgroundJob(false, for: "s1", now: end)
        machine.tick(now: end.addingTimeInterval(30))
        XCTAssertNotNil(machine.sessions["s1"])
        machine.tick(now: end.addingTimeInterval(61))
        XCTAssertNil(machine.sessions["s1"])
    }

    func testClearPid() {
        var machine = stoppedMachine()
        machine.setBackgroundJob(true, for: "s1", now: t0)
        machine.clearPid(for: "s1")
        XCTAssertNil(machine.sessions["s1"]?.claudePid)
        XCTAssertEqual(machine.sessions["s1"]?.hasBackgroundJob, false)
        XCTAssertTrue(machine.sessionPids.isEmpty)
    }
}
