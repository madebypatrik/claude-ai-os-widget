import ClaudePillCore
import SwiftUI

/// Group chips above the session list: click to show or hide a group. Every chip keeps its count.
struct GroupFilterBar: View {
    let groups: GroupStore
    let sessions: [Session]

    var body: some View {
        FlowLayout(spacing: 5) {
            chip("Alla", count: sessions.count, selected: groups.hidden.isEmpty, attention: nil) { groups.showAll() }
            ForEach(groups.names, id: \.self) { name in
                let members = sessions.filter { groups.name(of: $0.id) == name }
                if !members.isEmpty {
                    let selected = !groups.hidden.contains(name)
                    // A dot only on hidden groups: shown rows already carry their own.
                    chip(name, count: members.count, selected: selected,
                         attention: selected ? nil : members.first { $0.state.needsAttention }?.state) { groups.toggle(name) }
                }
            }
        }
    }

    private func chip(
        _ label: String, count: Int, selected: Bool, attention: AgentState?, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let attention { Circle().fill(Theme.color(for: attention)).frame(width: 6, height: 6) }
                Text(label).foregroundStyle(selected ? .white : Theme.gray)
                Text("\(count)").foregroundStyle(selected ? Theme.secondaryText : Theme.gray).monospacedDigit()
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(selected ? Theme.buttonBackground : .clear))
            .overlay(Capsule().strokeBorder(Theme.buttonBackground, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label), \(count) sessioner, \(selected ? "visas" : "dold")")
    }
}

/// Left-aligned rows that wrap when the chips do not fit on one line.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = frames(in: width, subviews: subviews)
        return CGSize(width: proposal.width ?? (frames.map(\.maxX).max() ?? 0), height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(in: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func frames(in width: CGFloat, subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }
}
