import Foundation

/// Estimates how long a working session has left, from how long earlier answers took.
///
/// An exact countdown is not possible: a point estimate is off by more than a factor of two about
/// half the time. An upper bound works, so this returns "most answers that ran this long were
/// finished within N minutes", or nil when there is too little to go on.
public enum TurnEstimator {
    /// Number of finished turns to keep and compare with.
    public static let historyLimit = 300
    /// Nothing is shown before a turn has run this long: many answers are done by then.
    static let minimumElapsed: TimeInterval = 30
    /// Earlier turns that must have run longer than the current one.
    static let minimumSamples = 15
    /// Share of comparable turns that finished within the bound (before rounding up).
    static let percentile = 0.8
    /// The bounds that can be shown. Anything longer shows nothing.
    static let boundsInMinutes = [1, 2, 3, 5, 10, 15]

    /// Upper bound in minutes for the time left, or nil when no useful estimate exists.
    public static func minutesLeft(elapsed: TimeInterval, history: [TimeInterval]) -> Int? {
        guard elapsed >= minimumElapsed else { return nil }
        // Whole 30-second steps, so the label does not flicker every second.
        let elapsed = (elapsed / 30).rounded(.down) * 30
        let remaining = history.filter { $0 > elapsed }.map { $0 - elapsed }.sorted()
        guard remaining.count >= minimumSamples else { return nil }
        let index = min(remaining.count - 1, Int(percentile * Double(remaining.count)))
        return boundsInMinutes.first { remaining[index] <= TimeInterval($0 * 60) }
    }
}
