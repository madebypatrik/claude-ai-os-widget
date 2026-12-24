@testable import ClaudePillCore
import XCTest

final class SessionGroupTests: XCTestCase {
    private func session(_ id: String, parent: String? = nil, state: AgentState = .working) -> Session {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var session = Session(id: id, cwd: "/Users/dev/projects/my-app", state: state, stateSince: t0, lastEventAt: t0)
        session.desktopId = "local_\(id)"
        session.parentDesktopId = parent.map { "local_\($0)" }
        return session
    }

    private func outline(_ sessions: [Session]) -> [String] {
        SessionGroup.groups(from: sessions).map { ([$0.parent] + $0.children).map(\.id).joined(separator: ">") }
    }

    func testSideChatsGoUnderTheirParent() {
        XCTAssertEqual(outline([session("a"), session("b"), session("c", parent: "a")]), ["a>c", "b"])
    }

    func testWaitingSideChatLiftsItsParent() {
        let list = [session("c", parent: "b", state: .yourTurn), session("a"), session("b")]
        XCTAssertEqual(outline(list), ["b>c", "a"])
        XCTAssertEqual(SessionGroup.groups(from: list)[0].waitingChildren, 1)
    }

    func testMissingParentNestedChatsAndLoops() {
        XCTAssertEqual(outline([session("x", parent: "gone")]), ["x"])
        XCTAssertEqual(outline([session("a"), session("b", parent: "a"), session("c", parent: "b")]), ["a>b>c"])
        XCTAssertEqual(outline([session("a", parent: "b"), session("b", parent: "a")]), ["a", "b"])
    }

    func testParentLinkComesFromTheEvent() {
        var machine = StateMachine()
        var event = HookEvent(eventName: "UserPromptSubmit", sessionId: "s1", cwd: "/Users/dev/projects/my-app")
        event.desktopId = "local_s1"
        event.parentDesktopId = "local_p"
        machine.handle(event)
        XCTAssertEqual(machine.sessions["s1"]?.parentDesktopId, "local_p")
    }
}
