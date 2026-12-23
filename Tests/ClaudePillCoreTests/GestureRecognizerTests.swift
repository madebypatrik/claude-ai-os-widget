import XCTest
@testable import ClaudePillCore

final class GestureRecognizerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// A synthetic upright hand with its wrist at (`x`, 0.3).
    private func hand(x: Double, extended: [Bool], thumb: ThumbPose = .tucked) -> HandJoints {
        let y = 0.3
        func finger(_ offset: Double, _ out: Bool) -> HandJoints.Finger {
            HandJoints.Finger(
                base: HandPoint(x: x + offset, y: y + 0.10),
                middle: HandPoint(x: x + offset, y: y + 0.15),
                tip: HandPoint(x: x + offset, y: y + (out ? 0.22 : 0.12))
            )
        }
        let thumbTip: HandPoint = switch thumb {
        case .tucked: HandPoint(x: x - 0.02, y: y + 0.10)
        case .side: HandPoint(x: x - 0.12, y: y + 0.12)
        case .up: HandPoint(x: x - 0.03, y: y + 0.25)
        }
        return HandJoints(
            wrist: HandPoint(x: x, y: y),
            thumb: HandJoints.Finger(
                base: HandPoint(x: x - 0.05, y: y + 0.05),
                middle: HandPoint(x: x - 0.06, y: y + 0.08),
                tip: thumbTip
            ),
            index: finger(-0.03, extended[0]),
            middle: finger(0.0, extended[1]),
            ring: finger(0.03, extended[2]),
            little: finger(0.06, extended[3])
        )
    }

    private enum ThumbPose { case tucked, side, up }

    private func open(_ x: Double) -> HandJoints { hand(x: x, extended: [true, true, true, true], thumb: .side) }
    private func peace(_ x: Double) -> HandJoints { hand(x: x, extended: [true, true, false, false]) }
    private func fist(_ x: Double) -> HandJoints { hand(x: x, extended: [false, false, false, false]) }
    private func thumbsUp(_ x: Double) -> HandJoints { hand(x: x, extended: [false, false, false, false], thumb: .up) }

    /// Feeds `hands` 0.1 s apart and returns every gesture recognized.
    private func run(_ recognizer: inout GestureRecognizer, _ hands: [HandJoints?], start: Double = 0) -> [Gesture] {
        hands.enumerated().compactMap { i, hand in
            recognizer.feed(hand, at: t0.addingTimeInterval(start + Double(i) * 0.1))
        }
    }

    // MARK: - Shapes

    func testShapes() {
        XCTAssertEqual(HandShape(open(0.5)), .open)
        XCTAssertEqual(HandShape(peace(0.5)), .peace)
        XCTAssertEqual(HandShape(thumbsUp(0.5)), .thumbsUp)
        XCTAssertEqual(HandShape(fist(0.5)), .other)
    }

    // MARK: - Swipes

    func testOpenHandSwipeRightIsNextTab() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [open(0.3), open(0.4), open(0.5), open(0.6)]), [.nextTab])
    }

    func testOpenHandSwipeLeftIsPreviousTab() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [open(0.7), open(0.6), open(0.5), open(0.4)]), [.previousTab])
    }

    func testPeaceSwipesSwitchApps() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [peace(0.3), peace(0.45), peace(0.6)]), [.nextApp])
        var l = GestureRecognizer()
        XCTAssertEqual(run(&l, [peace(0.6), peace(0.45), peace(0.3)]), [.previousApp])
    }

    func testSlowDriftIsNoSwipe() {
        var r = GestureRecognizer()
        // 0.3 over 1.5 s: never 0.22 within 0.6 s.
        let hands = stride(from: 0.3, through: 0.6, by: 0.02).map { open($0) }
        XCTAssertEqual(run(&r, hands), [])
    }

    func testSmallMoveIsNoSwipe() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [open(0.4), open(0.45), open(0.5)]), [])
    }

    func testFistMovingIsNothing() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [fist(0.2), fist(0.4), fist(0.6)]), [])
    }

    func testShapeChangeMidwayIsNoSwipe() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [fist(0.3), fist(0.4), open(0.5), open(0.55)]), [])
    }

    func testLosingTheHandResets() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [open(0.3), open(0.4), nil, open(0.5), open(0.55)]), [])
    }

    // MARK: - Cooldown

    func testCooldownStopsDoubleFiring() {
        var r = GestureRecognizer()
        // Keeps moving right after the first swipe: only one gesture within the cooldown.
        let hands = [0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8].map { open($0) }
        XCTAssertEqual(run(&r, hands), [.nextTab])
    }

    func testSecondSwipeAfterCooldown() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [open(0.3), open(0.45), open(0.6)]), [.nextTab])
        XCTAssertEqual(run(&r, [open(0.6), open(0.45), open(0.3)], start: 1.5), [.previousTab])
    }

    // MARK: - Thumbs up

    func testThumbsUpHeldOpensWaitingSession() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, Array(repeating: thumbsUp(0.5), count: 7)), [.openWaitingSession])
    }

    func testBriefThumbsUpIsNothing() {
        var r = GestureRecognizer()
        XCTAssertEqual(run(&r, [thumbsUp(0.5), thumbsUp(0.5), fist(0.5), thumbsUp(0.5)]), [])
    }
}
