import AppKit
import SwiftUI

/// Three dots that hop one after the other: something is running in this chat.
///
/// Core Animation plays the loop outside the app, so dots that are always on screen cost next to
/// nothing, and they can't drift when SwiftUI animates the rows around them.
struct JumpingDots: View {
    var color: Color = Theme.yellow
    var dotSize: CGFloat = 3.5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Previews are drawn without a window, where Core Animation can't run.
    @MainActor static var drawsStill = false

    private var gap: CGFloat { dotSize * 0.6 }
    private var hop: CGFloat { dotSize }

    var body: some View {
        Group {
            if reduceMotion || Self.drawsStill {
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(color).frame(width: dotSize, height: dotSize) }
                }
            } else {
                DotsLayer(color: NSColor(color), dotSize: dotSize, gap: gap, hop: hop)
            }
        }
        .frame(width: dotSize * 3 + gap * 2, height: dotSize + hop)
        .accessibilityHidden(true)
    }
}

private struct DotsLayer: NSViewRepresentable {
    let color: NSColor
    let dotSize: CGFloat
    let gap: CGFloat
    let hop: CGFloat

    func makeNSView(context: Context) -> DotsView { DotsView(color: color, dotSize: dotSize, gap: gap, hop: hop) }
    func updateNSView(_ view: DotsView, context: Context) {}
}

private final class DotsView: NSView {
    private static let period: CFTimeInterval = 1.1
    private let dots = (0..<3).map { _ in CALayer() }
    private let hop: CGFloat

    init(color: NSColor, dotSize: CGFloat, gap: CGFloat, hop: CGFloat) {
        self.hop = hop
        super.init(frame: .zero)
        wantsLayer = true
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(x: CGFloat(index) * (dotSize + gap), y: 0, width: dotSize, height: dotSize)
            dot.cornerRadius = dotSize / 2
            dot.backgroundColor = color.cgColor
            layer?.addSublayer(dot)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Clicks belong to the row or the pill around the dots.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Leaving a window drops the animations, so they are added on every arrival.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        for (index, dot) in dots.enumerated() {
            dot.add(loop("transform.translation.y", from: 0, to: hop, index: index), forKey: "hop")
            dot.add(loop("opacity", from: 0.7, to: 1, index: index), forKey: "fade")
        }
    }

    /// Up and down during the first half, then a rest.
    private func loop(_ keyPath: String, from low: CGFloat, to high: CGFloat, index: Int) -> CAAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = [low, high, low, low]
        animation.keyTimes = [0, 0.25, 0.5, 1]
        animation.timingFunctions = [.init(name: .easeOut), .init(name: .easeIn), .init(name: .linear)]
        animation.duration = Self.period
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.beginTime = 1 + Double(index) * 0.15 // a fixed start keeps all dots in step
        return animation
    }
}
