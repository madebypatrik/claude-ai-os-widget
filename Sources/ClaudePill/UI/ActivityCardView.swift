import ClaudePillCore
import Observation
import SwiftUI

@MainActor
@Observable
final class PanelModel {
    var isVisible = false
    /// false = small always-on widget, true = full Live Activity card.
    var isExpanded = false
    /// Local servers Claude started, shown under the chats.
    let servers = DevServerMonitor()
    /// Close button (×) on the card.
    @ObservationIgnored var onClose: (() -> Void)?
    /// Check button: "I'm done with this chat" – removes it from the list.
    @ObservationIgnored var onDone: ((Session) -> Void)?
}

/// Small check button that marks a chat as done (removes it from ClaudePill until it acts again).
struct DoneButton: View {
    let action: () -> Void
    var size: CGFloat = 13
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: hovering ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(hovering ? Theme.green : Theme.gray)
                .frame(width: size + 9, height: size + 9)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help("Markera som klar – jag behöver inte svara mer")
    }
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
            content
            if !panel.servers.servers.isEmpty {
                ServerList(monitor: panel.servers).padding(.top, 12)
            }
            if showsButtons {
                buttons.padding(.top, 14)
            }
        }
        .padding(EdgeInsets(top: 14, leading: 18, bottom: 16, trailing: 18))
        .frame(width: Theme.cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.cardBackground)
        )
        .task(id: panel.isVisible) {
            // Scan for servers only while the card is open.
            while panel.isVisible, !Task.isCancelled {
                await panel.servers.refresh()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Claude Code")
                .foregroundStyle(Theme.source)
            Spacer()
            Text(headerTrailing)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            if sessions.count == 1 {
                DoneButton(action: { panel.onDone?(sessions[0]) }, size: 14)
            }
        }
        .font(.system(size: 13))
    }

    private var headerTrailing: String {
        switch sessions.count {
        case 0: ""
        case 1: sessions[0].projectName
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
        } else if sessions.count == 1 {
            OpenableArea(action: { onOpen(sessions[0]) }) {
            VStack(alignment: .leading, spacing: 4) {
                if let chat = sessions[0].title {
                    Text(chat)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help("Chatt: \(chat)")
                }
                title(for: sessions[0])
                subtitle(for: sessions[0])
            }
            }
        } else {
            VStack(spacing: 2) {
                ForEach(sessions) { session in
                    HStack(spacing: 2) {
                        SessionRow(session: session, now: store.now) { onOpen(session) }
                        DoneButton(action: { panel.onDone?(session) })
                    }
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
        } else if session.state == .yourTurn {
            detail = Text("Väntat")
        } else if session.state == .idle {
            detail = Text("Startad")
        } else {
            detail = Text("Pågår")
        }
        return Text("\(detail) · \(Text(time).monospacedDigit())")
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

    /// Sessions open from their own row, so the footer only holds what a row can't do:
    /// opening Claude when nothing runs, and snoozing while someone waits.
    private var showsButtons: Bool { sessions.isEmpty || !store.attentionSessions.isEmpty }

    @ViewBuilder
    private var buttons: some View {
        if sessions.isEmpty {
            Button("Öppna Claude") { onOpen(nil) }
                .buttonStyle(CardButtonStyle())
        } else {
            Button("Påminn om 5 min", action: onSnooze)
                .buttonStyle(CardButtonStyle(foreground: Theme.secondaryText))
        }
    }
}

/// Makes a block clickable with the same hover highlight as a session row.
private struct OpenableArea<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hovering ? 0.06 : 0)))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -8)
        .onHover { hovering = $0 }
        .help("Öppna chatten")
    }
}

private struct SessionRow: View {
    let session: Session
    let now: Date
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                StatusDot(state: session.state, size: 8, animated: false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(rowName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(detailLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(Theme.elapsed(since: session.stateSince, now: now))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(session.state.needsAttention ? Theme.color(for: session.state) : Theme.gray)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hovering ? 0.06 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    /// The chat on top so you see which conversation it is; the project goes on the line below.
    private var hasChatTitle: Bool { session.title.map { !$0.isEmpty && $0 != session.projectName } ?? false }

    private var rowName: String { hasChatTitle ? session.title! : session.projectName }

    /// "project · status", or only the status when the row already shows the project.
    private var detailLine: String { hasChatTitle ? "\(session.projectName) · \(statusLine)" : statusLine }

    private var statusLine: String {
        switch session.state.displayState {
        case .needsApproval: session.pendingTool?.plainText ?? "Väntar på godkännande"
        case .yourTurn: "Din tur"
        case .idle: "Redo"
        default: "Arbetar"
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

/// "Servrar": local servers Claude started. Click opens the page, the stop button ends it.
private struct ServerList: View {
    let monitor: DevServerMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Servrar")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.gray)
                .padding(.leading, 8)
                .padding(.bottom, 2)
            ForEach(monitor.servers) { server in
                HStack(spacing: 2) {
                    ServerRow(server: server) { monitor.open(server) }
                    IconButton(symbol: "stop.circle", hoverColor: Theme.orange, help: "Stoppa servern") {
                        monitor.stop(server)
                    }
                }
            }
        }
    }
}

private struct ServerRow: View {
    let server: DevServer
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle().fill(Theme.green).frame(width: 6, height: 6).padding(.horizontal, 1)
                Text(server.projectName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Text("localhost:\(String(server.port))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovering ? .white : Theme.gray)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hovering ? 0.06 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help("Öppna \(server.url.absoluteString) · \(server.folder)")
    }
}

/// Small round icon button, like the done check.
private struct IconButton: View {
    let symbol: String
    let hoverColor: Color
    let help: String
    let action: () -> Void
    var size: CGFloat = 13
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: hovering ? symbol + ".fill" : symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(hovering ? hoverColor : Theme.gray)
                .frame(width: size + 9, height: size + 9)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help(help)
    }
}
