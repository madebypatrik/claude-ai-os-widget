import ClaudePillCore
import SwiftUI

/// Panel root: small always-on widget, or the full card when expanded.
struct WidgetContainer: View {
    let store: SessionStore
    let panel: PanelModel
    let port: UInt16
    let onOpen: (Session?) -> Void
    let onSnooze: () -> Void

    var body: some View {
        Group {
            if panel.isExpanded {
                ActivityCardView(store: store, panel: panel, port: port, onOpen: onOpen, onSnooze: onSnooze)
            } else {
                CompactWidgetView(
                    store: store, onOpen: onOpen, onSnooze: onSnooze, onExpand: { panel.isExpanded = true },
                    onDone: { panel.onDone?($0) }
                )
            }
        }
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 20, trailing: 16)) // room for the shadow
        .scaleEffect(panel.isVisible ? 1 : 0.6, anchor: .top)
        .opacity(panel.isVisible ? 1 : 0)
        .animation(.spring(duration: 0.2), value: panel.isVisible)
        .animation(.spring(duration: 0.2), value: panel.isExpanded)
        .environment(\.colorScheme, .dark)
        // The window is taller than the card (see ActivityPanelController.relayout).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Small widget: one compact row per session. Click a row to open Claude.
struct CompactWidgetView: View {
    static let width: CGFloat = 240

    let store: SessionStore
    let onOpen: (Session?) -> Void
    let onSnooze: () -> Void
    let onExpand: () -> Void
    var onDone: (Session) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 2) {
            if store.sessions.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.gray)
                    Text("Ingen aktiv session")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            } else {
                ForEach(store.sessionGroups.flatMap { [$0.parent] + $0.children }) { session in
                    HStack(spacing: 0) {
                        CompactRow(session: session, now: store.now) { onOpen(session) }
                        DoneButton(action: { onDone(session) }, size: 12)
                    }
                        .contextMenu {
                            Button("Pausa") { store.pause(session.id) }
                            Button("Markera som klar") { onDone(session) }
                            Button("Öppna Claude") { onOpen(session) }
                            Button("Påminn om 5 min", action: onSnooze)
                                .disabled(!session.state.needsAttention)
                            Button("Visa detaljer", action: onExpand)
                        }
                }
            }
        }
        .padding(6)
        .frame(width: Self.width)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.cardBackground)
        )
    }
}

private struct CompactRow: View {
    let session: Session
    let now: Date
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                StatusDot(state: session.shownState, size: 7)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(session.shownState.needsAttention ? Theme.color(for: session.state) : .white)
                        .lineLimit(1)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 6)
                Text(Theme.elapsed(since: session.stateSince, now: now))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.gray)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(hovering ? 0.07 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Öppna Claude (\(session.fullName))")
    }

    private var title: String {
        switch session.shownState {
        case .needsApproval where session.pendingTool?.asksUser == true: "Claude har en fråga"
        case .needsApproval: "Väntar på godkännande"
        case .yourTurn: "Din tur"
        case .idle: "Redo"
        default: "Arbetar"
        }
    }

    private var detail: String {
        if session.state == .needsApproval, let tool = session.pendingTool {
            return "\(session.fullName) · \(tool.isCommand ? tool.detail ?? tool.name : tool.name)"
        }
        return session.fullName
    }
}
