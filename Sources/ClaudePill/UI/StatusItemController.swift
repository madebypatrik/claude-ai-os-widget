import AppKit
import ClaudePillCore
import SwiftUI

/// Hosting view that lets clicks fall through to the click view underneath.
private final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Custom status item view. Using our own view instead of `statusItem.button` means macOS
/// draws no hover/press highlight box around the pill: the pill is the whole click area.
private final class PillClickView: NSView {
    var onClick: ((_ isRightClick: Bool) -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClick?(event.modifierFlags.contains(.control))
    }

    override func rightMouseDown(with event: NSEvent) {
        onClick?(true)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// `NSStatusItem` with the SwiftUI pill. Left click toggles the card, right click shows the menu.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let clickView = PillClickView()
    private let hostingView: PassthroughHostingView<PillView>
    private let store: SessionStore
    let pillModel = PillModel()
    /// Attention state per session at the last check, to spot sessions that just started waiting.
    private var lastAttention: [String: AgentState] = [:]
    private var announcementTask: Task<Void, Never>?
    static let announcementDuration: Duration = .milliseconds(2500)

    var onLeftClick: (() -> Void)?
    var buildMenu: (() -> NSMenu)?

    init(store: SessionStore) {
        self.store = store
        hostingView = PassthroughHostingView(rootView: PillView(store: store, model: pillModel))
        super.init()

        clickView.setAccessibilityRole(.button)
        clickView.setAccessibilityLabel("ClaudePill")
        clickView.onClick = { [weak self] isRightClick in self?.clicked(isRightClick: isRightClick) }
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        clickView.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.centerXAnchor.constraint(equalTo: clickView.centerXAnchor),
            hostingView.centerYAnchor.constraint(equalTo: clickView.centerYAnchor),
        ])
        // Deprecated but still the only way to get a status item without the system highlight.
        statusItem.view = clickView
        resize()
        observe()
    }

    /// Screen rect of the pill – anchor for the card.
    var buttonScreenRect: NSRect? {
        guard let window = clickView.window else { return nil }
        return window.convertToScreen(clickView.convert(clickView.bounds, to: nil))
    }

    private func observe() {
        withObservationTracking {
            _ = store.aggregateState
            _ = store.sessions.first?.displayName
            _ = store.sessions.count
            _ = store.now // elapsed time in the pill can change its width
            _ = store.attentionSessions.map { "\($0.id)\($0.state)" }
            _ = store.sessions.contains(where: \.hasBackgroundJob)
            _ = pillModel.announcement
            _ = pillModel.style
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                // Let SwiftUI update first, then size the item to the new pill.
                try? await Task.sleep(for: .milliseconds(30))
                self?.announceNewWaiters()
                self?.resize()
                self?.observe()
            }
        }
    }

    /// Chats that show as waiting; one with a job still running does not.
    private var waitingSessions: [Session] { store.attentionSessions.filter(\.shownState.needsAttention) }

    /// While any chat waits for you, the pill keeps sliding between the chat name and
    /// "Väntar på ditt svar" (or "2 väntar på ditt svar") until you act on it.
    private func announceNewWaiters() {
        let waiting = waitingSessions
        let current = Dictionary(uniqueKeysWithValues: waiting.map { ($0.id, $0.state) })
        let changed = current != lastAttention
        lastAttention = current

        // Only the named pill has room for the message; the compact pill stays small.
        if waiting.isEmpty || pillModel.style != .named {
            // You answered (or the chats moved on): stop and settle on the regular content.
            announcementTask?.cancel()
            announcementTask = nil
            if pillModel.announcement != nil {
                withAnimation(.spring(duration: 0.4)) { pillModel.announcement = nil }
            }
            return
        }
        // Keep the running loop; restart it when someone new starts waiting so the message shows first.
        guard changed || announcementTask == nil else { return }
        announcementTask?.cancel()
        announcementTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self {
                let message = Self.waitingMessage(for: self.waitingSessions)
                withAnimation(.spring(duration: 0.4)) { self.pillModel.announcement = message }
                try? await Task.sleep(for: Self.announcementDuration)
                guard !Task.isCancelled else { return }
                withAnimation(.spring(duration: 0.4)) { self.pillModel.announcement = nil }
                try? await Task.sleep(for: Self.announcementDuration)
            }
        }
    }

    static func waitingMessage(for waiting: [Session]) -> String? {
        guard !waiting.isEmpty else { return nil }
        let approvals = waiting.filter { $0.state == .needsApproval }.count
        if waiting.count == 1 {
            return approvals == 1 ? "Väntar på godkännande" : "Väntar på ditt svar"
        }
        return approvals == 0 ? "\(waiting.count) väntar på ditt svar" : "\(waiting.count) väntar på dig"
    }

    private func resize() {
        hostingView.layoutSubtreeIfNeeded()
        // Exactly as wide as the pill, so the click area has no extra padding around it.
        let width = max(20, ceil(hostingView.fittingSize.width))
        statusItem.length = width
        let height = NSStatusBar.system.thickness
        clickView.frame = NSRect(x: 0, y: 0, width: width, height: height)
    }

    private func clicked(isRightClick: Bool) {
        if isRightClick, let menu = buildMenu?() {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: clickView.bounds.height + 4), in: clickView)
        } else {
            onLeftClick?()
        }
    }
}
