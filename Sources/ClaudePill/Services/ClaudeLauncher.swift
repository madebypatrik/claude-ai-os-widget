import AppKit
import ClaudePillCore

/// Opens the Claude desktop app. For chats that run in the app, it jumps straight to that chat
/// with `claude://code/continue?session=local_…`; other sessions (terminal) just bring Claude forward.
@MainActor
enum ClaudeLauncher {
    static let bundleIdentifiers = ["com.anthropic.claudefordesktop"]

    /// CLI session id → desktop chat id. Only hits are cached: a chat can be created later.
    private static var desktopIds: [String: String] = [:]

    static func isClaude(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier else { return false }
        return bundleIdentifiers.contains(id)
    }

    static var isFrontmost: Bool { isClaude(NSWorkspace.shared.frontmostApplication) }

    /// Opens the chat for `sessionId` (a Claude Code CLI session id), or the app if there is none.
    static func open(sessionId: String?) {
        guard let sessionId else { return activate() }
        if let cached = desktopIds[sessionId], openChat(cached) { return }
        let root = DesktopSessionLookup.defaultRoot(home: NSHomeDirectory())
        Task.detached(priority: .userInitiated) {
            let desktopId = DesktopSessionLookup.desktopId(forCLISession: sessionId, root: root)
            await MainActor.run {
                if let desktopId {
                    desktopIds[sessionId] = desktopId
                    if openChat(desktopId) { return }
                }
                activate()
            }
        }
    }

    private static func openChat(_ desktopId: String) -> Bool {
        guard let url = DesktopSessionLookup.continueURL(desktopId: desktopId) else { return false }
        return NSWorkspace.shared.open(url)
    }

    private static func activate() {
        if let running = NSWorkspace.shared.runningApplications.first(where: { isClaude($0) }) {
            running.activate()
            return
        }
        for id in bundleIdentifiers {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
    }
}
