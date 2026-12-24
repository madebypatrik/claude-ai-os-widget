import ClaudePillCore
import Observation
import SwiftUI

@MainActor
@Observable
final class PanelModel {
    var isVisible = false
    /// false = small always-on widget, true = full Live Activity card.
    var isExpanded = false
    /// Chats whose side chats are folded away (session ids).
    var foldedGroups: Set<String> = []
    /// The pause list is folded away until asked for.
    var showsPaused = false
    /// Local servers Claude started, shown under the chats.
    let servers = DevServerMonitor()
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
        .onHover { hovering = $0 }
        .pointingHand()
        .help("Markera som klar – jag behöver inte svara mer")
    }
}

/// Shows the pointing hand over a button, and gives the arrow back if the button disappears.
private struct PointingHand: ViewModifier {
    @State private var inside = false

    func body(content: Content) -> some View {
        content
            .onHover { now in
                guard now != inside else { return }
                inside = now
                if now { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if inside { NSCursor.pop() }
                inside = false
            }
    }
}

extension View {
    func pointingHand() -> some View { modifier(PointingHand()) }
}

/// The full card. Every row has the same three columns: a status that turns into an action when
/// you hover the row, the name, and a time that turns into "mark as done".
struct ActivityCardView: View {
    let store: SessionStore
    let panel: PanelModel
    let port: UInt16
    let onOpen: (Session?) -> Void
    let onSnooze: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Between all rows, in every section.
    private static let rowSpacing: CGFloat = 2

    /// Everything that changes which rows the card holds. Only these changes animate.
    private struct Layout: Equatable {
        var rows: [String], paused: [String], folded: Set<String>, showsPaused: Bool
        var servers: Int
    }

    private var layout: Layout {
        Layout(rows: store.sessionGroups.flatMap { [$0.parent.id] + $0.children.map(\.id) },
               paused: store.pausedSessions.map(\.id), folded: panel.foldedGroups, showsPaused: panel.showsPaused,
               servers: panel.servers.servers.count)
    }

    /// New rows fade in once there is room for them; old ones are gone before the rest closes up.
    private static let rowTransition = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.1)),
        removal: .opacity.animation(.easeOut(duration: 0.1))
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 4)
            if store.sessions.isEmpty { empty } else { chats }
            if !store.pausedSessions.isEmpty {
                section { paused }
            }
            if !panel.servers.servers.isEmpty {
                section { servers }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
        .frame(width: Theme.cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.cardBackground)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .animation(reduceMotion ? nil : .smooth(duration: Theme.foldDuration), value: layout)
        .task(id: panel.isVisible) {
            // Scan for servers only while the card is open.
            while panel.isVisible, !Task.isCancelled {
                await panel.servers.refresh()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Claude Code")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.source)
            Spacer()
            if store.sessions.contains(where: \.shownState.needsAttention) { SnoozeButton(action: onSnooze) }
        }
        .padding(.leading, 8)
        .frame(height: 26)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Ingen aktiv session")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                Text("Lyssnar på 127.0.0.1:\(String(port))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.leading, 8)
            Button("Öppna Claude") { onOpen(nil) }
                .buttonStyle(CardButtonStyle())
                .pointingHand()
        }
    }

    private var chats: some View {
        VStack(spacing: Self.rowSpacing) {
            ForEach(store.sessionGroups) { group in
                let folded = panel.foldedGroups.contains(group.id)
                row(group.parent, group: group, folded: folded)
                    .transition(Self.rowTransition)
                if !folded {
                    ForEach(group.children) { child in
                        row(child)
                            .padding(.leading, 28)
                            .overlay(alignment: .leading) {
                                // Ties side chats to the chat above; bridges the gap between rows.
                                Rectangle().fill(Theme.buttonBackground).frame(width: 1)
                                    .padding(.vertical, -Self.rowSpacing / 2)
                                    .offset(x: 17)
                            }
                            .transition(Self.rowTransition)
                    }
                }
            }
        }
    }

    private func row(_ session: Session, group: SessionGroup? = nil, folded: Bool = false) -> some View {
        let state = session.shownState
        let hasTitle = session.title.map { !$0.isEmpty && $0 != session.projectName } ?? false
        return CardRow(
            name: hasTitle ? session.title! : session.projectName,
            detail: detail(for: session, showsProject: hasTitle),
            trailing: Theme.elapsed(since: session.stateSince, now: store.now),
            help: "\(session.fullName) – \(Theme.pillLabel(for: state))",
            leadingAction: RowAction(symbol: "pause.fill", label: "Pausa – lägg undan till senare") { store.pause(session.id) },
            trailingAction: doneAction(session),
            action: { onOpen(session) }
        ) {
            StatusDot(state: state)
        } accessory: {
            if let group, !group.children.isEmpty {
                FoldButton(isFolded: folded, count: group.children.count,
                           waiting: folded ? group.waitingChildren : 0) { toggle(group) }
            }
        }
        .contextMenu {
            Button("Öppna chatten") { onOpen(session) }
            Button("Pausa") { store.pause(session.id) }
            Button("Markera som klar") { panel.onDone?(session) }
        }
    }

    /// The project, plus what Claude asks for. Other states are told by the status dot alone.
    private func detail(for session: Session, showsProject: Bool) -> Text? {
        let project = showsProject ? Text(session.projectName) : nil
        guard session.shownState == .needsApproval else { return project }
        let request = Text(session.pendingTool?.plainText ?? "Väntar på godkännande").foregroundStyle(Theme.orange)
        return project.map { Text("\($0) · \(request)") } ?? request
    }

    private func doneAction(_ session: Session) -> RowAction {
        RowAction(symbol: "checkmark", label: "Markera som klar – jag behöver inte svara mer", hoverColor: Theme.green) {
            panel.onDone?(session)
        }
    }

    // MARK: - Paused chats and servers

    private func section(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Rectangle().fill(Theme.buttonBackground).frame(height: 1).padding(.bottom, 2)
            content()
        }
        .padding(.top, 6)
        .transition(Self.rowTransition)
    }

    /// "Pausade 2 ›": chats put aside, folded away until asked for.
    @ViewBuilder
    private var paused: some View {
        Button { panel.showsPaused.toggle() } label: {
            HStack(spacing: 6) {
                Text("Pausade \(store.pausedSessions.count)")
                Chevron(isOpen: panel.showsPaused)
                Spacer(minLength: 0)
            }
            .sectionTitle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHand()
        .help(panel.showsPaused ? "Dölj pausade chattar" : "Visa pausade chattar")
        if panel.showsPaused {
            ForEach(store.pausedSessions) { session in
                CardRow(
                    name: session.displayName, help: session.fullName,
                    leadingAction: RowAction(symbol: "play.fill", label: "Ta tillbaka till listan") { store.resume(session.id) },
                    trailingAction: doneAction(session),
                    action: { onOpen(session) }
                ) {
                    Image(systemName: "pause.fill").font(.system(size: 10)).foregroundStyle(Theme.gray)
                }
                .transition(Self.rowTransition)
            }
        }
    }

    /// Local servers Claude started. Click opens the page, the stop button ends it.
    @ViewBuilder
    private var servers: some View {
        Text("Servrar").sectionTitle()
        ForEach(panel.servers.servers) { server in
            CardRow(
                name: server.projectName, trailing: ":\(server.port)",
                help: "Öppna \(server.url.absoluteString) · \(server.folder)",
                leadingAction: RowAction(symbol: "stop.fill", label: "Stoppa servern", hoverColor: Theme.orange) {
                    panel.servers.stop(server)
                },
                trailingAction: RowAction(symbol: "arrow.up.right", label: "Öppna i webbläsaren") { panel.servers.open(server) },
                action: { panel.servers.open(server) }
            ) {
                StatusDot(state: .yourTurn)
            }
            .transition(Self.rowTransition)
        }
    }

    private func toggle(_ group: SessionGroup) {
        if panel.foldedGroups.remove(group.id) == nil { panel.foldedGroups.insert(group.id) }
    }
}

private extension View {
    func sectionTitle() -> some View {
        font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.gray)
            .padding(.horizontal, 10)
            .frame(height: 24)
    }
}

// MARK: - Rows

/// What a column in a row does while the row is hovered.
private struct RowAction {
    let symbol: String
    let label: String
    var hoverColor: Color = .white
    let run: () -> Void
}

private struct CardRow<Status: View, Accessory: View>: View {
    let name: String
    var detail: Text?
    var trailing = ""
    let help: String
    let leadingAction: RowAction
    let trailingAction: RowAction
    let action: () -> Void
    @ViewBuilder let status: Status
    @ViewBuilder let accessory: Accessory
    @State private var hovering = false

    init(name: String, detail: Text? = nil, trailing: String = "", help: String, leadingAction: RowAction,
         trailingAction: RowAction, action: @escaping () -> Void, @ViewBuilder status: () -> Status,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.name = name
        self.detail = detail
        self.trailing = trailing
        self.help = help
        self.leadingAction = leadingAction
        self.trailingAction = trailingAction
        self.action = action
        self.status = status()
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 0) {
            SwapSlot(showsAction: hovering, action: leadingAction) { status }
            Button(action: action) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                    detail?
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, minHeight: detail == nil ? 32 : 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help(help)
            accessory.padding(.leading, 6)
            SwapSlot(showsAction: hovering, action: trailingAction) {
                Text(trailing)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.gray)
                    .fixedSize()
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering ? 0.06 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

/// Shows information at rest and a button in the same place while the row is hovered.
private struct SwapSlot<Rest: View>: View {
    let showsAction: Bool
    let action: RowAction
    @ViewBuilder let rest: Rest
    @State private var hovering = false

    var body: some View {
        rest
            .opacity(showsAction ? 0 : 1)
            .scaleEffect(showsAction ? 0.6 : 1)
            .frame(minWidth: 28, minHeight: 28)
            .overlay {
                Button(action: action.run) {
                    Image(systemName: action.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(hovering ? action.hoverColor : Theme.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hovering ? 0.1 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .pointingHand()
                .help(action.label)
                .accessibilityLabel(action.label)
                .opacity(showsAction ? 1 : 0)
                .scaleEffect(showsAction ? 1 : 0.6)
            }
    }
}

private struct Chevron: View {
    let isOpen: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .bold))
            .rotationEffect(.degrees(isOpen ? 90 : 0))
    }
}

/// "2 ⌄" after a chat's name: shows or hides its side chats. Folded, it turns green when one of
/// them waits for you.
private struct FoldButton: View {
    let isFolded: Bool
    let count: Int
    let waiting: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("\(count)").font(.system(size: 11, weight: .medium).monospacedDigit())
                Chevron(isOpen: !isFolded)
            }
            .foregroundStyle(waiting > 0 ? Theme.green : hovering ? .white : Theme.secondaryText)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Capsule().fill(Color.white.opacity(hovering ? 0.14 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .pointingHand()
        .help(help)
    }

    private var help: String {
        guard isFolded else { return "Dölj underchattar" }
        let show = "Visa \(count) underchatt\(count == 1 ? "" : "ar")"
        return waiting > 0 ? "\(show), \(waiting) väntar på dig" : show
    }
}

private struct SnoozeButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "bell").font(.system(size: 10, weight: .medium))
                Text("Påminn om 5 min").font(.system(size: 12))
            }
            .foregroundStyle(hovering ? .white : Theme.secondaryText)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Capsule().fill(Color.white.opacity(hovering ? 0.06 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .pointingHand()
        .help("Dölj kortet och påminn om 5 minuter")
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
