@testable import ClaudePillCore
import XCTest

final class DevServerScanTests: XCTestCase {
    let home = "/Users/dev"

    let ps = """
      1     0 /sbin/launchd
    100     1 /Applications/Claude.app/Contents/MacOS/Claude
    110   100 /Applications/Claude.app/Contents/Helpers/disclaimer -- /bin/bash -c cd my-app && exec npx next dev -p 3318
    111   110 npm exec next dev -p 3318
    112   111 next-server (v16.4.6)
    120   100 /Applications/Claude.app/Contents/Helpers/disclaimer -- claude
    121   120 claude
    130   121 npm exec figma-console-mcp@latest
    131   130 node
    140     1 node /Users/dev/projects/web-app/node_modules/.bin/next dev --port 3107
    141   140 next-server (v16.3.4)
    150     1 /opt/homebrew/opt/postgresql/bin/postgres -D /opt/homebrew/var/postgresql
    160     1 /Applications/Raycast.app/Contents/MacOS/Raycast
    161   160 /Applications/Raycast.app/Contents/Helpers/Raycast Backend
    """

    let lsof = """
    p112
    n*:3318
    p121
    n127.0.0.1:64186
    p131
    n[::1]:9227
    p141
    n*:3107
    n[::1]:3107
    p150
    n[::1]:5432
    p161
    n127.0.0.1:7265
    """

    let cwd = """
    p112
    n/Users/dev/projects/my-app
    p121
    n/Users/dev/projects/my-app
    p131
    n/Users/dev/projects/my-app
    p141
    n/Users/dev/projects/web-app
    p150
    n/opt/homebrew/var/postgresql
    p161
    n/Users/dev/projects
    """

    func testFindsClaudeServersAndSkipsMCPAndOtherApps() {
        let servers = DevServerScan.servers(
            listeners: DevServerScan.listeners(fromLsof: lsof),
            processes: DevServerScan.processes(fromPS: ps),
            folders: DevServerScan.folders(fromLsof: cwd),
            home: home
        )
        XCTAssertEqual(servers.map(\.port), [3107, 3318])
        XCTAssertEqual(servers.map(\.projectName), ["web-app", "my-app"])
        // Stopping covers the wrappers Claude started, not Claude itself.
        XCTAssertEqual(servers[1].processChain, [112, 111, 110])
        XCTAssertEqual(servers[0].processChain, [141, 140])
    }

    func testClaudesOwnProcessIsNotAServer() {
        let ps = """
        10     1 /Applications/Claude.app/Contents/MacOS/Claude
        11    10 /Applications/Claude.app/Contents/Helpers/disclaimer -- claude
        12    11 /Users/dev/Library/Application Support/Claude/claude-code/claude.app/Contents/MacOS/claude --args-from-env
        """
        let servers = DevServerScan.servers(
            listeners: [(pid: 12, port: 51993)],
            processes: DevServerScan.processes(fromPS: ps),
            folders: [12: "/Users/dev/projects"],
            home: home
        )
        XCTAssertEqual(servers, [])
    }
}
