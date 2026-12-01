import ClaudePillCore
import SwiftUI

/// Short message that slides into the pill, e.g. "Väntar på ditt svar", then slides out again.
@MainActor
@Observable
final class PillModel {
    var announcement: String?
}

/// The menu bar pill. Idle: just a dot. Otherwise a black capsule with dot, chat name and waiting time.
struct PillView: View {
    let store: SessionStore
    let model: PillModel

    var body: some View {
        let state = store.aggregateState.displayState
        let count = store.sessions.count

        Group {
            if state == .idle {
                // Idle: a quiet gray dot, still clickable for settings.
                StatusDot(state: .idle)
                    .frame(width: 24, height: 20)
                    .background(Capsule().fill(Color.black))
            } else {
                // Minimal: black capsule, a pulsing status dot, the chat name and the waiting time.
                HStack(spacing: 6) {
                    StatusDot(state: state, pulses: true)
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
                            regularContent(count: count)
                                .transition(.push(from: .bottom))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .clipped()
                }
                .padding(.horizontal, 10)
                // Fixed width: switching chats or names never makes the pill jump.
                .frame(width: Self.activeWidth, height: 20)
                .background(Capsule().fill(Color.black))
            }
        }
        .fixedSize()
        .animation(.spring(duration: 0.25), value: state)
    }

    @ViewBuilder
    private func regularContent(count: Int) -> some View {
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
            if count > 1 {
                Text("\(count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.gray)
            }
        }
    }

    static let activeWidth: CGFloat = 210

}

struct StatusDot: View {
    let state: AgentState
    var size: CGFloat = 8
    /// Pulse for every active state (menu bar pill). Otherwise only while working.
    var pulses = false

    var body: some View {
        let dot = Circle()
            .fill(Theme.color(for: state))
            .frame(width: size, height: size)
        let display = state.displayState
        if display == .working || (pulses && display != .idle) {
            // Calm breathing: slower when the dot asks for you than while Claude works.
            let duration = display.needsAttention ? 1.1 : 0.8
            dot.phaseAnimator([1.0, 0.25]) { content, opacity in
                content.opacity(opacity)
            } animation: { _ in .easeInOut(duration: duration) }
        } else {
            dot
        }
    }
}
