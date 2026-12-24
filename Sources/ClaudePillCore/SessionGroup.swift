import Foundation

/// A chat and the side chats started from it.
public struct SessionGroup: Identifiable, Equatable, Sendable {
    public var parent: Session
    public var children: [Session]
    public var id: String { parent.id }

    /// Side chats that need the user, so a folded group can still say so.
    public var waitingChildren: Int { children.filter { $0.shownState.needsAttention }.count }

    /// Groups sessions, keeping their order. A group sits where its most urgent member would,
    /// so a waiting side chat lifts its parent. One level: side chats of side chats go under the
    /// topmost chat. A side chat whose parent is not in the list stands on its own.
    public static func groups(from sessions: [Session]) -> [SessionGroup] {
        let byDesktopId = Dictionary(
            sessions.compactMap { s in s.desktopId.map { ($0, s) } }, uniquingKeysWith: { first, _ in first }
        )
        func root(of session: Session) -> Session {
            var current = session
            var visited: Set<String> = [session.id]
            while let parentId = current.parentDesktopId, let parent = byDesktopId[parentId] {
                guard visited.insert(parent.id).inserted else { return session } // broken data: a loop
                current = parent
            }
            return current
        }

        var groups: [SessionGroup] = []
        var index: [String: Int] = [:]
        for session in sessions {
            let top = root(of: session)
            let position: Int
            if let known = index[top.id] {
                position = known
            } else {
                position = groups.count
                index[top.id] = position
                groups.append(SessionGroup(parent: top, children: []))
            }
            if session.id != top.id { groups[position].children.append(session) }
        }
        return groups
    }
}
