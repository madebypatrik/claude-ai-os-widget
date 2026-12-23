import Foundation

/// A point in normalized image coordinates (0...1), origin bottom left, as Vision reports it.
/// `x` is already mirrored so that it grows towards the user's right, as in a mirror.
public struct HandPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    func distance(to other: HandPoint) -> Double {
        ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
    }
}

/// The joints of one hand that the recognizer needs. Missing joints make the hand unreadable.
public struct HandJoints: Equatable, Sendable {
    public struct Finger: Equatable, Sendable {
        /// Knuckle where the finger meets the palm.
        public var base: HandPoint
        /// Middle joint (for the thumb: the joint below the tip).
        public var middle: HandPoint
        public var tip: HandPoint

        public init(base: HandPoint, middle: HandPoint, tip: HandPoint) {
            self.base = base
            self.middle = middle
            self.tip = tip
        }
    }

    public var wrist: HandPoint
    public var thumb: Finger
    public var index: Finger
    public var middle: Finger
    public var ring: Finger
    public var little: Finger

    public init(wrist: HandPoint, thumb: Finger, index: Finger, middle: Finger, ring: Finger, little: Finger) {
        self.wrist = wrist
        self.thumb = thumb
        self.index = index
        self.middle = middle
        self.ring = ring
        self.little = little
    }
}

/// What the hand looks like in one frame.
public enum HandShape: Equatable, Sendable {
    /// Four or five fingers stretched out.
    case open
    /// Index and middle finger out, ring and little finger folded (a V).
    case peace
    /// Only the thumb out, pointing up.
    case thumbsUp
    case other

    public init(_ hand: HandJoints) {
        func isExtended(_ finger: HandJoints.Finger) -> Bool {
            // A stretched finger has its tip clearly farther from the wrist than its middle joint.
            hand.wrist.distance(to: finger.tip) > hand.wrist.distance(to: finger.middle) * 1.1
        }
        let index = isExtended(hand.index)
        let middle = isExtended(hand.middle)
        let ring = isExtended(hand.ring)
        let little = isExtended(hand.little)
        let fingers = [index, middle, ring, little].filter { $0 }.count

        // The thumb is out when its tip is well away from the index knuckle.
        let palmSize = hand.wrist.distance(to: hand.middle.base)
        let thumbOut = hand.thumb.tip.distance(to: hand.index.base) > palmSize * 0.6

        if fingers >= 4 {
            self = .open
        } else if index && middle && !ring && !little {
            self = .peace
        } else if fingers == 0 && thumbOut && hand.thumb.tip.y > hand.index.base.y + palmSize * 0.3 {
            self = .thumbsUp
        } else {
            self = .other
        }
    }
}

public enum Gesture: Equatable, Sendable {
    case nextTab
    case previousTab
    case nextApp
    case previousApp
    case openWaitingSession
}

public struct GestureRecognizerConfig: Sendable {
    /// How far the hand must move sideways, as a share of the image width.
    public var swipeDistance: Double = 0.22
    /// The movement must happen within this time.
    public var swipeWindow: TimeInterval = 0.6
    /// How long a thumbs up must be held.
    public var holdDuration: TimeInterval = 0.5
    /// No new gesture for this long after one was recognized.
    public var cooldown: TimeInterval = 1.0

    public init() {}
}

/// Turns a stream of hand frames into gestures. Pure: time is passed in, nothing is kept but
/// the last fraction of a second of wrist positions and shapes.
public struct GestureRecognizer: Sendable {
    private struct Sample {
        var time: Date
        var x: Double
        var shape: HandShape
    }

    public var config: GestureRecognizerConfig
    private var samples: [Sample] = []
    private var cooldownUntil: Date = .distantPast
    private var thumbsUpSince: Date?

    public init(config: GestureRecognizerConfig = GestureRecognizerConfig()) {
        self.config = config
    }

    /// Feeds one frame. `hand` is nil when no hand was seen.
    public mutating func feed(_ hand: HandJoints?, at time: Date) -> Gesture? {
        guard let hand else {
            samples.removeAll()
            thumbsUpSince = nil
            return nil
        }
        let shape = HandShape(hand)
        samples.append(Sample(time: time, x: hand.wrist.x, shape: shape))
        samples.removeAll { time.timeIntervalSince($0.time) > config.swipeWindow }

        guard time >= cooldownUntil else { return nil }

        if shape == .thumbsUp {
            let since = thumbsUpSince ?? time
            thumbsUpSince = since
            if time.timeIntervalSince(since) >= config.holdDuration {
                return fire(.openWaitingSession, at: time)
            }
            return nil
        }
        thumbsUpSince = nil

        guard shape == .open || shape == .peace else { return nil }
        // Only samples with the same shape count, so a hand that changes shape mid-way is no swipe.
        let same = samples.filter { $0.shape == shape }
        guard let first = same.first else { return nil }
        let dx = hand.wrist.x - first.x
        guard abs(dx) >= config.swipeDistance else { return nil }

        switch (shape, dx > 0) {
        case (.open, true): return fire(.nextTab, at: time)
        case (.open, false): return fire(.previousTab, at: time)
        case (.peace, true): return fire(.nextApp, at: time)
        default: return fire(.previousApp, at: time)
        }
    }

    private mutating func fire(_ gesture: Gesture, at time: Date) -> Gesture {
        cooldownUntil = time.addingTimeInterval(config.cooldown)
        samples.removeAll()
        thumbsUpSince = nil
        return gesture
    }
}
