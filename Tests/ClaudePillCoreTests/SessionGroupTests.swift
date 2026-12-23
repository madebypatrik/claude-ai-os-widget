import XCTest
@testable import ClaudePillCore

final class SessionGroupTests: XCTestCase {
    private let groups = SessionGroup.defaults

    func testParseAcceptsOnlyKnownGroups() {
        XCTAssertEqual(SessionGroup.parse(" hemsidan.\n", groups: groups), "Hemsidan")
        XCTAssertEqual(SessionGroup.parse("**Vardag**", groups: groups), "Vardag")
        XCTAssertEqual(SessionGroup.parse("Övrigt", groups: groups), "Övrigt")
        XCTAssertNil(SessionGroup.parse("I think Hemsidan", groups: groups))
        XCTAssertNil(SessionGroup.parse("", groups: groups))
    }

    func testLoadFallsBackToDefaults() {
        XCTAssertEqual(SessionGroup.load(nil), groups)
        XCTAssertEqual(SessionGroup.load(Data("not json".utf8)), groups)
        XCTAssertEqual(SessionGroup.load(Data("[]".utf8)), groups)
        let own = #"[{"name":"A","description":"a"},{"name":"A","description":"again"},{"name":"Övrigt","description":"x"}]"#
        XCTAssertEqual(SessionGroup.load(Data(own.utf8)), [SessionGroup(name: "A", description: "a")])
    }

    func testManualGroupIsNotOverwritten() {
        var assignments = GroupAssignments()
        assignments.set("Hemsidan", for: "s1", manual: false)
        assignments.set("Vardag", for: "s1", manual: true)
        assignments.set("Hemsidan", for: "s1", manual: false)
        XCTAssertEqual(assignments.group(for: "s1"), "Vardag")
    }

    func testOldestAssignmentIsDroppedAtTheLimit() {
        var assignments = GroupAssignments()
        for i in 0...GroupAssignments.limit { assignments.set("Vardag", for: "s\(i)", manual: false) }
        XCTAssertNil(assignments.group(for: "s0"))
        XCTAssertEqual(assignments.entries.count, GroupAssignments.limit)
    }
}
