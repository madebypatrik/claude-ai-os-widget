import XCTest
@testable import ClaudePillCore

final class TranscriptTitleTests: XCTestCase {
    func testLastCustomTitleWins() {
        let jsonl = """
        {"type":"user","message":{"content":"hi"}}
        {"type":"custom-title","customTitle":"First name","sessionId":"s1"}
        {"type":"assistant","message":{"content":"hello"}}
        {"type":"custom-title","customTitle":"Fix login bug","sessionId":"s1"}
        """
        XCTAssertEqual(TranscriptTitle.lastTitle(inJSONL: jsonl), "Fix login bug")
    }

    func testCustomTitleBeatsGeneratedTitle() {
        let jsonl = """
        {"type":"custom-title","customTitle":"Chosen title"}
        {"type":"ai-title","aiTitle":"Generated title"}
        """
        XCTAssertEqual(TranscriptTitle.lastTitle(inJSONL: jsonl), "Chosen title")
    }

    func testGeneratedTitleIsFallback() {
        XCTAssertEqual(TranscriptTitle.lastTitle(inJSONL: #"{"type":"ai-title","aiTitle":"Generated title"}"#), "Generated title")
    }

    func testCutOffFirstLineAndNoTitle() {
        let jsonl = """
        tle","customTitle":"broken"}
        {"type":"user","message":{"content":"the word -title\\" in a prompt"}}
        """
        XCTAssertNil(TranscriptTitle.lastTitle(inJSONL: jsonl))
    }

    func testLongTitleIsShortened() {
        let long = String(repeating: "a", count: 100)
        let title = TranscriptTitle.lastTitle(inJSONL: #"{"type":"custom-title","customTitle":"\#(long)"}"#)
        XCTAssertEqual(title?.count, TranscriptTitle.maxLength)
        XCTAssertEqual(title?.last, "…")
    }

    func testDecodesTranscriptPath() throws {
        let data = Data(#"{"hook_event_name":"Stop","session_id":"s1","transcript_path":"/Users/dev/.claude/projects/my-app/s1.jsonl"}"#.utf8)
        XCTAssertEqual(try HookEvent.decode(data).transcriptPath, "/Users/dev/.claude/projects/my-app/s1.jsonl")
    }

    func testSessionKeepsTitleAndShowsProjectWithChat() {
        var machine = StateMachine()
        var start = HookEvent(eventName: "UserPromptSubmit", sessionId: "s1", cwd: "/Users/dev/projects/my-app")
        start.title = "Fix login bug"
        machine.handle(start, now: Date(timeIntervalSince1970: 0))
        // A later event without a title (transcript not readable) keeps the known title.
        machine.handle(HookEvent(eventName: "Stop", sessionId: "s1", cwd: "/Users/dev/projects/my-app"), now: Date(timeIntervalSince1970: 1))
        let session = try! XCTUnwrap(machine.sessions["s1"])
        XCTAssertEqual(session.displayName, "Fix login bug")
        XCTAssertEqual(session.fullName, "my-app · Fix login bug")
    }

    func testFullNameWithoutTitleIsProject() {
        let session = Session(id: "s1", cwd: "/Users/dev/projects/my-app", stateSince: .distantPast, lastEventAt: .distantPast)
        XCTAssertEqual(session.fullName, "my-app")
        XCTAssertEqual(session.displayName, "my-app")
    }
}
