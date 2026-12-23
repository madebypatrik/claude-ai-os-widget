import ClaudePillCore
import SwiftUI

/// The menu bar pill. Idle: just an icon. Otherwise a small dark capsule: brand icon, a status ring and the time
/// in the current state. Kept minimal on purpose so macOS never hides it behind the notch or other items.
struct PillView: View {
    let store: SessionStore

    var body: some View {
        let state = store.aggregateState.displayState

        let job = store.sessions.contains { $0.showsBackgroundJob }

        Group {
            if state == .idle, !job {
                // Idle: brand icon on a black capsule so it stands out on any menu bar color.
                Image(systemName: Theme.brandSymbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.brand)
                    .frame(width: 28, height: 20)
                    .background(Capsule().fill(Theme.cardBackground))
                    .overlay(Capsule().strokeBorder(Theme.brand.opacity(0.9), lineWidth: 1))
                .transition(.opacity)
            } else {
                HStack(spacing: 5) {
                    Image(systemName: Theme.brandSymbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.brand)
                    StatusRing(state: state)
                        .frame(width: job ? 16 : nil, height: job ? 16 : nil)
                        .overlay {
                            if job { BackgroundJobRing() } // green and yellow: a background job runs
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
                .overlay {
                    if state.needsAttention {
                        AttentionPulse() // your turn / approval: calm brand-colored breathing
                    } else {
                        Capsule().strokeBorder(Theme.brand.opacity(0.9), lineWidth: 1)
                    }
                }
                .help(job ? "\(Theme.pillLabel(for: state)) – \(Theme.backgroundJobLabel)" : Theme.pillLabel(for: state))
            }
        }
        .fixedSize()
        .animation(.spring(duration: 0.25), value: state)
    }
}

/// The pill's only status indicator. Working: spinning arc. Otherwise a ring in the state color
/// (green = your turn, orange = waiting for approval).
struct StatusRing: View {
    let state: AgentState
    var size: CGFloat = 10

    var body: some View {
        if state.displayState == .working {
            Spinner(size: size, color: Theme.secondaryText, lineWidth: 2)
        } else {
            Circle()
                .strokeBorder(Theme.color(for: state), lineWidth: 2)
                .frame(width: size, height: size)
        }
    }
}

/// Small rotating arc, shown in the pill while the agent works.
struct Spinner: View {
    var size: CGFloat = 9
    var color: Color = Theme.brand
    var lineWidth: CGFloat = 1.6
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.15, to: 1)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spinning)
            .onAppear { spinning = true }
    }
}

/// Slow breathing glow in the brand color (VS Code blue / Claude orange) while you are needed.
/// Calm on purpose: a 1.4 s fade, no hard blinking.
struct AttentionPulse: View {
    var body: some View {
        Capsule()
            .fill(Theme.brand.opacity(0.28))
            .overlay(Capsule().strokeBorder(Theme.brand, lineWidth: 1.5))
            .phaseAnimator([1.0, 0.3]) { content, level in
                content.opacity(level)
            } animation: { _ in .easeInOut(duration: 1.4) }
            .allowsHitTesting(false)
    }
}

struct StatusDot: View {
    let state: AgentState
    var size: CGFloat = 8
    /// Pulsing ring around the dot: a background job still runs for this chat.
    var backgroundJob = false

    var body: some View {
        let dot = Circle()
            .fill(Theme.color(for: state))
            .frame(width: size, height: size)
        Group {
            if state.displayState == .working {
                dot.phaseAnimator([1.0, 0.3]) { content, opacity in
                    content.opacity(opacity)
                } animation: { _ in .easeInOut(duration: 0.8) }
            } else {
                dot
            }
        }
        .frame(width: size + 6, height: size + 6)
        .overlay {
            if backgroundJob {
                BackgroundJobRing()
            }
        }
    }
}

/// Pulses like before and changes between green and yellow. The color switches while the ring is faint.
struct BackgroundJobRing: View {
    private enum Phase: CaseIterable {
        case green, greenFaint, yellowFaint, yellow

        var color: Color { self == .green || self == .greenFaint ? Theme.green : Theme.yellow }
        var opacity: Double { self == .green || self == .yellow ? 1 : 0.25 }
    }

    var body: some View {
        Circle()
            .strokeBorder(lineWidth: 1.5)
            .phaseAnimator(Phase.allCases) { content, phase in
                content.foregroundStyle(phase.color).opacity(phase.opacity)
            } animation: { phase in
                .easeInOut(duration: phase == .yellowFaint ? 0.2 : 1.2)
            }
    }
}
