import ClaudePillCore
import SwiftUI

/// How the menu bar pill looks. Chosen in Settings.
enum PillStyle: String, CaseIterable, Sendable {
    /// Brand icon, a status ring and the time in the current state. Small enough that macOS
    /// never hides it behind the notch or other menu bar items. Default.
    case compact
    /// Black capsule with a pulsing dot, the chat name and the waiting time at a fixed width.
    /// While a chat waits it slides between the name and "Väntar på ditt svar".
    case named

    var label: String {
        switch self {
        case .compact: "Kompakt (ring och timer)"
        case .named: "Med chattnamn"
        }
    }
}

/// Pill state that is not session data: the chosen style and the slide-in message.
@MainActor
@Observable
final class PillModel {
    var style: PillStyle = .compact
    /// Short message that slides into the named pill, e.g. "Väntar på ditt svar".
    var announcement: String?
}

/// The menu bar pill, in the style chosen in Settings.
struct PillView: View {
    let store: SessionStore
    let model: PillModel

    var body: some View {
        let state = store.sessions.map(\.shownState).max() ?? .idle
        Group {
            switch model.style {
            case .compact: compactPill(state: state)
            case .named: namedPill(state: state)
            }
        }
        .fixedSize()
        .animation(.spring(duration: 0.25), value: state)
    }

    // MARK: - Compact: brand icon, status ring, timer

    @ViewBuilder
    private func compactPill(state: AgentState) -> some View {
        if state == .idle {
            // Idle: brand icon on a black capsule so it stands out on any menu bar color.
            Image(systemName: Theme.brandSymbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.brand)
                .frame(width: 28, height: 20)
                .background(Capsule().fill(Theme.cardBackground))
                .transition(.opacity)
        } else {
            HStack(spacing: 5) {
                Image(systemName: Theme.brandSymbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.brand)
                if state == .working {
                    JumpingDots()
                } else {
                    StatusRing(state: state)
                }
                if let top = store.sessions.first {
                    Text(Theme.elapsed(since: top.stateSince, now: store.now))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(state == .working ? Theme.secondaryText : Theme.color(for: state))
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 9)
            .frame(height: 20)
            .background(Capsule().fill(Theme.cardBackground))
            .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity)) // slides out from the icon
            .help(Theme.pillLabel(for: state))
        }
    }

    // MARK: - Named: pulsing dot, chat name, waiting time

    @ViewBuilder
    private func namedPill(state: AgentState) -> some View {
        if state == .idle {
            // Idle: a quiet gray dot, still clickable for settings.
            StatusDot(state: .idle)
                .frame(width: 24, height: 20)
                .background(Capsule().fill(Color.black))
        } else {
            HStack(spacing: 6) {
                StatusDot(state: state, pulses: true).frame(width: 14)
                // One slot: the announcement pushes the regular content up and out, then back.
                ZStack(alignment: .leading) {
                    if let message = model.announcement {
                        Text(message)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.color(for: state))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.push(from: .bottom))
                    } else {
                        namedContent
                            .transition(.push(from: .bottom))
                    }
                }
                .frame(maxWidth: .infinity)
                .clipped()
            }
            .padding(.horizontal, 10)
            // Fixed width: switching chats or names never makes the pill jump.
            .frame(width: Self.namedWidth, height: 20)
            .background(Capsule().fill(Color.black))
            .help(Theme.pillLabel(for: state))
        }
    }

    private var namedContent: some View {
        HStack(spacing: 6) {
            if let top = store.sessions.first {
                // Name takes the free space and truncates; time and count stay put on the right.
                Text(top.displayName)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if top.state.needsAttention {
                    Text(Theme.elapsed(since: top.stateSince, now: store.now))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.color(for: top.state))
                }
            }
            if store.sessions.count > 1 {
                Text("\(store.sessions.count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.gray)
            }
        }
    }

    static let namedWidth: CGFloat = 210
}

/// The compact pill's status indicator while Claude is not working: a ring in the state color
/// (green = your turn, orange = waiting for approval).
struct StatusRing: View {
    let state: AgentState
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .strokeBorder(Theme.color(for: state), lineWidth: 2)
            .frame(width: size, height: size)
    }
}

struct StatusDot: View {
    let state: AgentState
    var size: CGFloat = 8
    /// Calm breathing while the dot asks for you (named pill).
    var pulses = false

    var body: some View {
        if state.displayState == .working {
            // Wider than a dot, but takes the same room so the rows line up.
            JumpingDots().frame(width: size, height: size)
        } else {
            let dot = Circle()
                .fill(Theme.color(for: state))
                .frame(width: size, height: size)
            if pulses, state.needsAttention {
                dot.phaseAnimator([1.0, 0.25]) { content, opacity in
                    content.opacity(opacity)
                } animation: { _ in .easeInOut(duration: 1.1) }
            } else {
                dot
            }
        }
    }
}
