import CoreGraphics
import XCTest
@testable import PiStatusBarKit

final class BotEngineTests: XCTestCase {
    private let deg = Double.pi / 180

    // MARK: easing and tracks

    func testEaseInOutHitsItsEndsAndMiddle() {
        XCTAssertEqual(CubicBezier.inOut(0), 0, accuracy: 1e-9)
        XCTAssertEqual(CubicBezier.inOut(0.5), 0.5, accuracy: 1e-6)
        XCTAssertEqual(CubicBezier.inOut(1), 1, accuracy: 1e-9)
    }

    func testOvershootEaseGoesPastTheTarget() {
        XCTAssertGreaterThan(CubicBezier.over(0.8), 1, "the bounce comes from y leaving [0, 1]")
    }

    func testTrackHoldsItsEndsAndInterpolates() {
        let linear = CubicBezier(0, 0, 1, 1)
        let keys = [BotKey(t: 1, v: 0, ease: linear), BotKey(t: 3, v: 10, ease: linear)]
        XCTAssertEqual(sampleTrack(keys, at: 0), 0, "before the first key: its value")
        XCTAssertEqual(sampleTrack(keys, at: 1.5), 2.5, accuracy: 1e-6)
        XCTAssertEqual(sampleTrack(keys, at: 9), 10, "after the last key: its value")
    }

    // MARK: engine

    func testWaitingStartsLookingUpAndHops() {
        let bot = BotEngine(state: .waiting, at: 0)
        let start = bot.frame(at: 0, reduceMotion: false)
        XCTAssertEqual(start.pitch, 16 * deg, accuracy: 1e-9)
        XCTAssertEqual(start.y, 0)
        XCTAssertEqual(start.lids, 1)
        XCTAssertEqual(bot.frame(at: 0.28, reduceMotion: false).y, -1.6, accuracy: 1e-9, "top of the hop")
    }

    func testBlinkIsAnEventInTheClip() {
        let bot = BotEngine(state: .waiting, at: 0)
        XCTAssertEqual(bot.frame(at: 0.85, reduceMotion: false).lids, 1)
        XCTAssertEqual(bot.frame(at: 0.9, reduceMotion: false).lids, 1, "the blink starts at the 0.9 s event")
        XCTAssertEqual(bot.frame(at: 0.9 + 0.26 * 0.45, reduceMotion: false).lids, 0.06, accuracy: 1e-6,
                       "shut at 45% of the blink")
        XCTAssertEqual(bot.frame(at: 0.9 + 0.26, reduceMotion: false).lids, 1, "open again")
    }

    func testFaceChangesThroughABlink() {
        let bot = BotEngine(state: .done, at: 0)
        XCTAssertEqual(bot.frame(at: 0.29, reduceMotion: false).face, .neutral)
        XCTAssertEqual(bot.frame(at: 0.31, reduceMotion: false).face, .neutral, "the eyes shut first")
        XCTAssertEqual(bot.frame(at: 0.31 + 0.26 * 0.5, reduceMotion: false).face, .happy, "swapped while shut")
    }

    func testDoneHandsOverToIdleAndStaysThere() {
        let bot = BotEngine(state: .done, at: 0)
        _ = bot.frame(at: 1, reduceMotion: false)
        XCTAssertEqual(bot.state, .done)
        _ = bot.frame(at: 2.7, reduceMotion: false)
        XCTAssertEqual(bot.state, .idle, "Done plays once (2.6 s), then rests")
        _ = bot.frame(at: 2.8, reduceMotion: false)
        XCTAssertEqual(bot.state, .idle, "second tick: still idle, not replaying Done")
    }

    func testWorkingCyclesThroughItsClips() {
        let bot = BotEngine(state: .working, seed: 7, at: 0)
        var names: Set<String> = [bot.clipName]
        var t = 0.0
        while t < 13 {
            _ = bot.frame(at: t, reduceMotion: false)
            names.insert(bot.clipName)
            t += 1 / 30
        }
        XCTAssertEqual(names, ["Rock", "Scan", "Busy"], "one round of the shuffle plays every clip")
    }

    func testFullTurnBridgesTheShortWayRound() {
        let bot = BotEngine(state: .working, at: 0)
        _ = bot.frame(at: 0, reduceMotion: false)
        // Switch states mid-way: the next frames ease from the old pose, and no
        // single 1/60 s step turns the head by more than a few degrees.
        bot.set(.idle, at: 0.5)
        var last = bot.frame(at: 0.5, reduceMotion: false)
        var t = 0.5
        while t < 1 {
            t += 1 / 60
            let p = bot.frame(at: t, reduceMotion: false)
            var step = abs(p.roll - last.roll).truncatingRemainder(dividingBy: 2 * .pi)
            step = min(step, 2 * .pi - step)
            XCTAssertLessThan(step, 6 * deg)
            last = p
        }
    }

    func testHeldFramesAreEqualSoTheViewCanSkipThem() {
        // BotView skips a frame equal to the last one; with Reduce Motion an
        // idle bot repeats its pose between blinks, so those frames cost nothing.
        let bot = BotEngine(state: .idle, at: 0)
        _ = bot.frame(at: 0.40, reduceMotion: true) // past the start-up bridge
        XCTAssertEqual(bot.frame(at: 0.5, reduceMotion: true), bot.frame(at: 0.6, reduceMotion: true))
    }

    func testReduceMotionHoldsOnePose() {
        let bot = BotEngine(state: .working, at: 0)
        let a = bot.frame(at: 0.5, reduceMotion: true)
        let b = bot.frame(at: 1.0, reduceMotion: true)
        XCTAssertEqual(a.roll, -8 * deg, accuracy: 1e-9)
        XCTAssertEqual(b.roll, -8 * deg, accuracy: 1e-9)
        XCTAssertEqual(a.y, b.y)
    }

    func testReduceMotionShowsTheNewStatePoseAtOnce() {
        let bot = BotEngine(state: .working, at: 0)
        _ = bot.frame(at: 0.5, reduceMotion: true)
        bot.set(.waiting, at: 1)
        let p = bot.frame(at: 1.05, reduceMotion: true) // well inside the 0.35 s bridge
        XCTAssertEqual(p, BotClips.still(.waiting), "no glide from the working pose")
        XCTAssertEqual(p.pitch, 16 * deg, accuracy: 1e-9)
        XCTAssertEqual(p.roll, 0)
        XCTAssertEqual(p.scale, 1)
        XCTAssertEqual(p.lids, 1)
    }

    func testIdleRequestDoesNotCutDoneShort() {
        let bot = BotEngine(state: .working, at: 0)
        XCTAssertTrue(bot.request(.done, at: 1))
        XCTAssertEqual(bot.state, .done)
        XCTAssertFalse(bot.request(.idle, at: 1.4), "the next poll tick sends Idle")
        XCTAssertEqual(bot.state, .done, "second tick: Done keeps playing")
        XCTAssertFalse(bot.request(.done, at: 1.8), "same state: nothing to do")
        XCTAssertTrue(bot.request(.working, at: 2.2), "a new turn still interrupts Done")
        XCTAssertEqual(bot.state, .working)
    }

    // MARK: shape

    private func subpaths(_ path: CGPath) -> Int {
        var count = 0
        path.applyWithBlock { if $0.pointee.type == .moveToPoint { count += 1 } }
        return count
    }

    func testFacingYouTheBallHasTwoEyeHoles() {
        let path = BotShape.path(BotPose())
        XCTAssertEqual(subpaths(path), 3, "ball plus two eyes")
        let box = path.boundingBoxOfPath
        XCTAssertEqual(box.midX, 11, accuracy: 0.01)
        XCTAssertEqual(box.width, 16.8, accuracy: 0.01, "the ball is 2 × 8.4 pt")
    }

    func testTurnedAwayTheEyesAreHidden() {
        XCTAssertEqual(subpaths(BotShape.path(BotPose(yaw: .pi))), 1, "only the ball")
    }

    func testHopsStayInsideTheMenuBarSlot() {
        let bot = BotEngine(state: .done, at: 0)
        var t = 0.0
        while t < 2.6 {
            let box = BotShape.path(bot.frame(at: t, reduceMotion: false)).boundingBoxOfPath
            XCTAssertGreaterThanOrEqual(box.minY, -0.01, "t=\(t)")
            XCTAssertLessThanOrEqual(box.maxY, 22.01, "t=\(t)")
            t += 1 / 60
        }
    }
}
