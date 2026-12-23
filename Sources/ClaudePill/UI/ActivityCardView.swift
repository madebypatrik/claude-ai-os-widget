import ClaudePillCore
import Observation
import SwiftUI

@MainActor
@Observable
final class PanelModel {
    var isVisible = false
    /// false = small always-on widget, true = full Live Activity card.
    var isExpanded = false
    /// The pause list is folded away until asked for.
    var showsPaused = false
    /// Close button (×) on the card.
    @ObservationIgnored var onClose: (() -> Void)?
}

/// The full Live Activity–style card (expanded widget).
struct ActivityCardView: View {
    let store: SessionStore
    let panel: PanelModel
    let port: UInt16
    let onOpen: (Session?) -> Void
    let onSnooze: () -> Void

    private var sessions: [Session] { store.sessions }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 8)
            if store.groups.isEnabled, !sessions.isEmpty {
                GroupFilterBar(groups: store.groups, sessions: sessions).padding(.bottom, 10)
            }
            content.padding(.bottom, 14)
            if !store.pausedSessions.isEmpty {
                pausedSection.padding(.bottom, 14)
            }
            buttons
        }
        .padding(EdgeInsets(top: 14, leading: 18, bottom: 16, trailing: 18))
        .frame(width: Theme.cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.brand.opacity(0.55), lineWidth: 1)
        )
    }

    private var header: some View {
        HStack {
            Text("Claude Code")
                .foregroundStyle(Theme.source)
            Spacer()
            Text(headerTrailing)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            Button { panel.onClose?() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Theme.buttonBackground))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Stäng (visas igen om 2 min om du fortfarande behövs)")
        }
        .font(.system(size: 13))
    }

    private var headerTrailing: String {
        switch sessions.count {
        case 0: ""
        case 1: sessions[0].displayName
        default: "\(sessions.count) sessioner"
        }
    }

    @ViewBuilder
    private var content: some View {
        if sessions.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ingen aktiv session")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white)
                Text("Lyssnar på 127.0.0.1:\(String(port))")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.bodyText)
            }
        } else if store.shownSessions.isEmpty {
            Text("Inget i valda grupper")
                .font(.system(size: 14))
                .foregroundStyle(Theme.bodyText)
        } else if sessions.count == 1 {
            VStack(alignment: .leading, spacing: 4) {
                title(for: sessions[0])
                subtitle(for: sessions[0])
                HStack(spacing: 6) {
                    Button("Pausa") { store.pause(sessions[0].id) }
                    Button("Stäng") { store.dismiss(sessions[0].id) }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 4)
            }
            .contextMenu { moveMenu(for: sessions[0]) }
        } else {
            VStack(spacing: 2) {
                ForEach(store.shownSessions) { session in
                    SessionRow(
                        session: session,
                        now: store.now,
                        minutesLeft: store.minutesLeft(for: session),
                        onPause: { store.pause(session.id) },
                        onDismiss: { store.dismiss(session.id) },
                        action: { onOpen(session) }
                    )
                    .contextMenu { moveMenu(for: session) }
                }
            }
        }
    }

    @ViewBuilder
    private func moveMenu(for session: Session) -> some View {
        if store.groups.isEnabled {
            Menu("Flytta till grupp") {
                ForEach(store.groups.names, id: \.self) { name in
                    Button(name) { store.groups.move(session.id, to: name) }
                }
            }
        }
    }

    private func title(for session: Session) -> some View {
        // Mockup: "Väntar på <godkännande>" with the key word in the accent color.
        let (lead, accentWord): (String, String) = switch session.state.displayState {
        case .needsApproval where session.pendingTool?.asksUser == true: ("Claude har en ", "fråga")
        case .needsApproval: ("Väntar på ", "godkännande")
        case .yourTurn: ("Svaret är klart – ", "din tur")
        case .idle: ("Redo", "")
        default: ("Arbetar", "")
        }
        let accent = session.state.needsAttention ? Theme.color(for: session.state) : .white
        return Text("\(Text(lead).foregroundStyle(.white))\(Text(accentWord).foregroundStyle(accent))")
            .font(.system(size: 20, weight: .medium))
    }

    private func subtitle(for session: Session) -> some View {
        let time = Theme.elapsed(since: session.stateSince, now: store.now)
        let detail: Text
        if session.state == .needsApproval || session.state == .toolPending, let tool = session.pendingTool {
            detail = toolText(tool)
        } else if session.showsBackgroundJob, session.state == .yourTurn || session.state == .idle {
            detail = Text(Theme.backgroundJobLabel)
        } else if session.state == .yourTurn {
            detail = Text("Väntat")
        } else if session.state == .idle {
            detail = Text("Startad")
        } else {
            detail = Text("Pågår")
        }
        // The header shows the chat name; keep the project visible here.
        let project = session.title == nil ? Text("") : Text("\(session.projectName) · ")
        let step = session.visiblePlan.map { " · \(Theme.planLabel($0))" } ?? ""
        let left = store.minutesLeft(for: session).map { " · oftast klar inom \($0) min" } ?? ""
        // While Claude works on, the job is noted after what Claude does.
        let working = session.state != .yourTurn && session.state != .idle
        let job = session.showsBackgroundJob && working ? " · \(Theme.backgroundJobLabel)" : ""
        return Text("\(project)\(detail)\(step)\(job) · \(Text(time).monospacedDigit())\(left)")
            .font(.system(size: 14))
            .foregroundStyle(Theme.bodyText)
            .lineLimit(2)
    }

    private func toolText(_ tool: ToolSummary) -> Text {
        if tool.asksUser { return Text(tool.plainText) }
        if tool.isCommand, let command = tool.detail {
            return Text("Vill köra \(Text(command).font(.system(size: 13, design: .monospaced)))")
        }
        return Text(tool.displayText)
    }

    private var pausedSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Divider().overlay(Theme.buttonBackground)
            Button { panel.showsPaused.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "pause.fill").font(.system(size: 9))
                    Text("Pausade")
                    Text("\(store.pausedSessions.count)")
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .background(Capsule().fill(Theme.buttonBackground))
                    Spacer()
                    Image(systemName: panel.showsPaused ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pausade sessioner, \(store.pausedSessions.count)")
            if panel.showsPaused {
                ForEach(store.pausedSessions) { session in
                    PausedRow(
                        session: session,
                        now: store.now,
                        onResume: { store.resume(session.id) },
                        onRemove: { store.remove(session.id) },
                        action: { onOpen(session) }
                    )
                }
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("Öppna Claude") { onOpen(store.attentionSessions.first ?? sessions.first) }
                .buttonStyle(CardButtonStyle())
            Button("Påminn om 5 min", action: onSnooze)
                .buttonStyle(CardButtonStyle(foreground: Theme.secondaryText))
                .disabled(store.attentionSessions.isEmpty)
        }
    }
}

private struct SessionRow: View {
    let session: Session
    let now: Date
    /// Upper bound for the time left. Nil = no useful estimate.
    let minutesLeft: Int?
    let onPause: () -> Void
    let onDismiss: () -> Void
    let action: () -> Void
    @State private var hovering = false
    @State private var hoveringClose = false

    var body: some View {
        HStack(spacing: 0) {
            openButton
            RowIconButton(symbol: "pause.fill", help: "Pausa: lägg i pauslistan", label: "Pausa \(session.displayName)", action: onPause)
            closeButton
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hovering ? 0.06 : 0)))
        .onHover { hovering = $0 }
    }

    /// Always visible (dimmed) so it can be found without hovering.
    private var closeButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(hoveringClose ? .white : Theme.secondaryText)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Theme.buttonBackground.opacity(hoveringClose ? 1 : 0)))
                .padding(.trailing, 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveringClose = $0 }
        .help("Stäng sessionen (visas igen när den behöver dig)")
        .accessibilityLabel("Stäng \(session.displayName)")
    }

    private var openButton: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                StatusDot(state: session.state, size: 8, backgroundJob: session.showsBackgroundJob)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(statusLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Theme.elapsed(since: session.stateSince, now: now))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(session.state.needsAttention ? Theme.color(for: session.state) : Theme.gray)
                    if let minutesLeft { timeLeft(minutesLeft) }
                }
                .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func timeLeft(_ minutes: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "clock").font(.system(size: 10))
            Text("<\(minutes) min").font(.system(size: 12).monospacedDigit())
        }
        .foregroundStyle(Theme.secondaryText)
        .help("Oftast klar inom \(minutes) min, räknat på dina tidigare svar")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Oftast klar inom \(minutes) minuter")
    }

    /// "project · status" when the chat has a name (the name is on the first line).
    private var statusLine: String {
        session.title == nil ? status : "\(session.projectName) · \(status)"
    }

    private var status: String {
        let base = switch session.state.displayState {
        case .needsApproval: session.pendingTool?.plainText ?? "Väntar på godkännande"
        case .yourTurn: "Din tur"
        case .idle: "Redo"
        default: "Arbetar"
        }
        if let plan = session.visiblePlan { return "\(base) · \(Theme.planLabel(plan))" }
        return session.showsBackgroundJob ? "\(base) · \(Theme.backgroundJobLabel)" : base
    }
}

private struct RowIconButton: View {
    let symbol: String
    let help: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(hovering ? .white : Theme.secondaryText)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Theme.buttonBackground.opacity(hovering ? 1 : 0)))
                .padding(.trailing, 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(label)
    }
}

/// A row in the pause list: quieter than an active one.
private struct PausedRow: View {
    let session: Session
    let now: Date
    let onResume: () -> Void
    let onRemove: () -> Void
    let action: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.displayName)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.bodyText)
                            .lineLimit(1)
                        if session.title != nil {
                            Text(session.projectName)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.gray)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(Theme.elapsed(since: session.pausedAt ?? now, now: now))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.gray)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            RowIconButton(symbol: "play.fill", help: "Ta tillbaka till listan", label: "Ta tillbaka \(session.displayName)", action: onResume)
            RowIconButton(symbol: "xmark", help: "Ta bort ur pauslistan", label: "Ta bort \(session.displayName)", action: onRemove)
                .padding(.trailing, 2)
        }
    }
}

private struct CardButtonStyle: ButtonStyle {
    var foreground: Color = .white
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(foreground.opacity(isEnabled ? 1 : 0.4))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.buttonBackground.opacity(configuration.isPressed ? 0.7 : 1))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}
