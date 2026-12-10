import XCTest
@testable import ClaudePillCore

final class DesktopSessionLookupTests: XCTestCase {
    private let cliId = "8f2c1a4e-0b7d-4c5e-9a31-2d6f0e8b7c11"

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let org = root.appendingPathComponent("account-1/org-1")
        try FileManager.default.createDirectory(at: org, withIntermediateDirectories: true)
        try Data(#"{"sessionId":"local_aaa","cliSessionId":"11111111-2222-3333-4444-555555555555","title":"Other"}"#.utf8)
            .write(to: org.appendingPathComponent("local_aaa.json"))
        try Data("{\"sessionId\":\"local_bbb-1\",\"cliSessionId\":\"\(cliId)\",\"title\":\"Fix login bug\"}".utf8)
            .write(to: org.appendingPathComponent("local_bbb-1.json"))
        return root
    }

    func testFindsDesktopChatForCLISession() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(DesktopSessionLookup.desktopId(forCLISession: cliId, root: root), "local_bbb-1")
    }

    func testTerminalSessionHasNoDesktopChat() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(DesktopSessionLookup.desktopId(forCLISession: "99999999-9999-9999-9999-999999999999", root: root))
        XCTAssertNil(DesktopSessionLookup.desktopId(forCLISession: cliId, root: root.appendingPathComponent("missing")))
    }

    func testRejectsIdsThatAreNotUUIDs() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(DesktopSessionLookup.desktopId(forCLISession: #"x","title":"Other"#, root: root))
        XCTAssertNil(DesktopSessionLookup.desktopId(forCLISession: "/Users/dev/projects/my-app", root: root))
    }

    func testContinueURL() {
        XCTAssertEqual(DesktopSessionLookup.continueURL(desktopId: "local_bbb-1")?.absoluteString,
                       "claude://code/continue?session=local_bbb-1")
        XCTAssertNil(DesktopSessionLookup.continueURL(desktopId: "local_x&session=last"))
        XCTAssertNil(DesktopSessionLookup.continueURL(desktopId: "abc"))
    }
}
