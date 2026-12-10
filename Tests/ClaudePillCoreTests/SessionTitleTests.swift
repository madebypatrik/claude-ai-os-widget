import XCTest
@testable import ClaudePillCore

final class SessionTitleTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: - Transcript parsing

    func testCustomTitleWinsOverAITitle() {
        var title = TranscriptTitle()
        title.consume(line: #"{"type":"ai-title","aiTitle":"Fix login bug","sessionId":"s1"}"#)
        XCTAssertEqual(title.title, "Fix login bug")
        title.consume(line: #"{"type":"custom-title","customTitle":"Login – hotfix","sessionId":"s1"}"#)
        XCTAssertEqual(title.title, "Login – hotfix")
        title.consume(line: #"{"type":"ai-title","aiTitle":"Something else","sessionId":"s1"}"#)
        XCTAssertEqual(title.title, "Login – hotfix")
    }

    func testLatestCustomTitleWins() {
        var title = TranscriptTitle()
        title.consume(line: #"{"type":"custom-title","customTitle":"Old name"}"#)
        title.consume(line: #"{"type":"custom-title","customTitle":"New name"}"#)
        XCTAssertEqual(title.title, "New name")
    }

    func testIgnoresOtherLinesAndBadInput() {
        var title = TranscriptTitle()
        title.consume(line: #"{"type":"user","message":{"content":"set custom-title\" please"}}"#)
        title.consume(line: #"{"type":"custom-title","customTitle":"   "}"#)
        title.consume(line: "not json -title\"")
        title.consume(line: "")
        XCTAssertNil(title.title)
    }

    func testTitleIsSingleLineAndShortened() {
        var title = TranscriptTitle()
        let long = String(repeating: "a", count: 300)
        title.consume(line: #"{"type":"custom-title","customTitle":"Two\nlines"}"#)
        XCTAssertEqual(title.title, "Two lines")
        title.consume(line: "{\"type\":\"custom-title\",\"customTitle\":\"\(long)\"}")
        XCTAssertEqual(title.title?.count, 120)
    }

    // MARK: - Allowed paths

    func testOnlyTranscriptsUnderClaudeProjectsAreAllowed() {
        let home = "/Users/dev"
        XCTAssertEqual(
            TranscriptTitle.allowedPath("/Users/dev/.claude/projects/-Users-dev-projects-my-app/abc.jsonl", home: home),
            "/Users/dev/.claude/projects/-Users-dev-projects-my-app/abc.jsonl"
        )
        XCTAssertNil(TranscriptTitle.allowedPath("/Users/dev/.ssh/id_ed25519", home: home))
        XCTAssertNil(TranscriptTitle.allowedPath("/Users/dev/.claude/projects/x/abc.json", home: home))
        XCTAssertNil(TranscriptTitle.allowedPath("/Users/dev/.claude/projects/../settings.jsonl", home: home))
        XCTAssertNil(TranscriptTitle.allowedPath("", home: home))
    }

    // MARK: - Incremental reader

    func testReaderPicksUpRenamesAndPartialLines() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent(".claude/projects/p")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("s1.jsonl")
        try Data((#"{"type":"user","message":"hi"}"# + "\n" + #"{"type":"ai-title","aiTitle":"First"}"# + "\n").utf8).write(to: file)

        let reader = TranscriptTitleReader(home: home.path)
        let title1 = await reader.title(transcriptPath: file.path)
        XCTAssertEqual(title1, "First")

        func append(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        }
        try append(#"{"type":"custom-title","custom"#) // line not finished yet
        let title2 = await reader.title(transcriptPath: file.path)
        XCTAssertEqual(title2, "First")
        try append(#"Title":"Renamed"}"# + "\n")
        let title3 = await reader.title(transcriptPath: file.path)
        XCTAssertEqual(title3, "Renamed")

        let outside = await reader.title(transcriptPath: home.appendingPathComponent("other.jsonl").path)
        XCTAssertNil(outside)
    }

    // MARK: - Session and state machine

    func testWorktreeIsNamedAfterRepo() {
        XCTAssertEqual(Session.projectName(for: "/Users/dev/projects/my-app/.claude/worktrees/brave-otter"), "my-app")
        XCTAssertEqual(Session.projectName(for: "/Users/dev/projects/my-app"), "my-app")
    }

    func testDisplayAndFullName() {
        var session = Session(id: "s1", cwd: "/Users/dev/projects/my-app", stateSince: t0, lastEventAt: t0)
        XCTAssertEqual(session.displayName, "my-app")
        XCTAssertEqual(session.fullName, "my-app")
        session.title = "Fix login bug"
        XCTAssertEqual(session.displayName, "Fix login bug")
        XCTAssertEqual(session.fullName, "Fix login bug · my-app")
    }

    func testDecodesTranscriptPath() throws {
        let json = #"{"hook_event_name":"Stop","session_id":"abc","cwd":"/x/proj","transcript_path":"/Users/dev/.claude/projects/p/abc.jsonl"}"#
        XCTAssertEqual(try HookEvent.decode(Data(json.utf8)).transcriptPath, "/Users/dev/.claude/projects/p/abc.jsonl")
    }

    func testStateMachineKeepsTranscriptPathAndTitle() {
        var machine = StateMachine()
        let path = "/Users/dev/.claude/projects/p/s1.jsonl"
        machine.handle(HookEvent(eventName: "UserPromptSubmit", sessionId: "s1", cwd: "/Users/dev/projects/my-app",
                                 transcriptPath: path), now: t0)
        machine.handle(HookEvent(eventName: "Stop", sessionId: "s1"), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.transcriptPath, path)

        XCTAssertTrue(machine.setTitle("Fix login bug", for: "s1"))
        XCTAssertFalse(machine.setTitle("Fix login bug", for: "s1"))
        XCTAssertFalse(machine.setTitle("Unknown", for: "missing"))
        XCTAssertEqual(machine.sessions["s1"]?.title, "Fix login bug")

        // A later event does not clear the title.
        machine.handle(HookEvent(eventName: "UserPromptSubmit", sessionId: "s1"), now: t0)
        XCTAssertEqual(machine.sessions["s1"]?.title, "Fix login bug")
    }
}
