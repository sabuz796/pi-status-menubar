import Foundation

// The menu bar bot's motion: keyframe clips with cubic-bezier easing, a state
// machine that shuffles clips, and blinks written into the clips. Pure math
// with no AppKit, so a pose at a given time can be tested; BotShape turns a
// pose into a path and BotView puts it on screen.

enum BotState: Equatable {
    case idle, working, waiting, done
}

// The coloured mark on the bot's top-right corner: a red ! while Pi waits for
// you, a green tick for a few seconds after a turn finishes.
enum BotBadge: Equatable {
    case attention, done
}

enum BotFace: Equatable {
    case neutral, surprised, inspect, happy
}

// Head angles are radians; x and y are points (y negative is up).
struct BotPose: Equatable {
    var yaw = 0.0, pitch = 0.0, roll = 0.0
    var x = 0.0, y = 0.0
    var squash = 0.0 // positive is wider and shorter, negative taller
    var scale = 1.0
    var lids = 1.0 // 1 open, 0 shut
    var face = BotFace.neutral
}

// CSS cubic-bezier: x(t) solved by Newton's method, then y(t). y may leave
// [0, 1], which is where the overshoot comes from.
struct CubicBezier {
    private let ax, bx, cx, ay, by, cy: Double

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        cx = 3 * x1; bx = 3 * (x2 - x1) - cx; ax = 1 - cx - bx
        cy = 3 * y1; by = 3 * (y2 - y1) - cy; ay = 1 - cy - by
    }

    func callAsFunction(_ x: Double) -> Double {
        var t = x
        for _ in 0..<6 {
            let fx = ((ax * t + bx) * t + cx) * t - x
            let d = (3 * ax * t + 2 * bx) * t + cx
            if abs(d) < 1e-6 { break }
            t -= fx / d
        }
        t = min(1, max(0, t))
        return ((ay * t + by) * t + cy) * t
    }

    static let inOut = CubicBezier(0.42, 0, 0.58, 1)
    static let out = CubicBezier(0.2, 0.8, 0.3, 1)
    static let soft = CubicBezier(0.6, 0, 0.25, 1)
    static let over = CubicBezier(0.35, 0.1, 0.25, 1.25) // settles past the target, then back
    static let up = CubicBezier(0.2, 0.7, 0.4, 1)
    static let down = CubicBezier(0.6, 0, 0.8, 0.4)
}

// One key: the value at time t, reached with the ease of the segment ending here.
struct BotKey {
    let t: Double, v: Double, ease: CubicBezier
}

private func k(_ t: Double, _ v: Double, _ ease: CubicBezier = .inOut) -> BotKey { BotKey(t: t, v: v, ease: ease) }

func sampleTrack(_ keys: [BotKey], at t: Double) -> Double {
    guard let first = keys.first else { return 0 }
    if t <= first.t { return first.v }
    for i in 1..<keys.count where t <= keys[i].t {
        let a = keys[i - 1], b = keys[i]
        let p = b.t > a.t ? (t - a.t) / (b.t - a.t) : 1
        return a.v + (b.v - a.v) * b.ease(p)
    }
    return keys[keys.count - 1].v
}

struct BotClip {
    let name: String
    let length: Double
    var yaw: [BotKey] = [], pitch: [BotKey] = [], roll: [BotKey] = [] // degrees
    var x: [BotKey] = [], y: [BotKey] = [], squash: [BotKey] = [], scale: [BotKey] = []
    var blinks: [Double] = []
    var faces: [(t: Double, face: BotFace)] = []
}

// Our own keyframes. The behaviour (a busy head while working, hops when done,
// breathing and glances when idle) is modelled on Grok Bot
// (https://grokbot.yin.wiki/, MIT); the numbers and timings are ours.
enum BotClips {
    static let breathe = BotClip(
        name: "Breathe", length: 4,
        yaw: [k(0, 0), k(0.9, 0), k(1.6, -10, .over), k(2.5, 7, .soft), k(3.5, 0)],
        roll: [k(0, 0), k(1.6, -3, .over), k(2.5, 2, .soft), k(3.5, 0)],
        scale: [k(0, 1), k(2, 1.04, .soft), k(4, 1, .soft)],
        blinks: [1.5, 3.45])

    static let look = BotClip(
        name: "Look", length: 6,
        yaw: [k(0, 0), k(0.5, 0), k(1.4, -30, .over), k(1.8, -28), k(2.75, 14, .soft), k(2.95, 6),
              k(4.1, 30, .over), k(5.75, 0, .soft)],
        pitch: [k(0, 0), k(0.5, 0), k(1.4, 16, .over), k(1.8, 14), k(2.75, -10, .soft), k(2.95, -20),
                k(4.1, 22, .over), k(5.75, 0, .soft)],
        roll: [k(0, 0), k(0.5, 0), k(1.4, -11, .over), k(2.75, 10, .soft), k(4.1, 15, .over), k(5.75, 0, .soft)],
        blinks: [1.15, 4.0])

    static let spin = BotClip(
        name: "Spin", length: 6,
        yaw: [k(0, 30), k(0.6, 17, .soft), k(1.1, 17), k(2, 3), k(2.7, 3), k(3.9, 40), k(4.3, 40),
              k(5.6, 390, .soft), k(6, 390)],
        pitch: [k(0, -15), k(0.6, -32, .soft), k(1.1, -32), k(2, -6), k(3.9, 8), k(5.6, -15, .soft)],
        roll: [k(0, 22), k(0.6, 15, .soft), k(2, 14), k(3.9, 24), k(5.6, 22, .soft)],
        blinks: [0.6, 2.07, 2.37, 4.25])

    static let rock = BotClip(
        name: "Rock", length: 3,
        yaw: [k(0, -5), k(1.35, 8, .soft), k(1.5, 8), k(2.85, -5, .soft), k(3, -5)],
        pitch: [k(0, 24), k(3, 24)],
        roll: [k(0, -32), k(1.35, 34, .soft), k(1.5, 34), k(2.85, -32, .soft), k(3, -32)],
        x: [k(0, -0.9), k(1.35, 0.4, .soft), k(1.5, 0.4), k(2.85, -0.9, .soft), k(3, -0.9)],
        faces: [(0, .surprised)])

    static let scan = BotClip(
        name: "Scan", length: 4.8,
        yaw: [k(0, 0), k(0.2, 0), k(1.4, -16, .soft), k(2.75, 16, .soft), k(3.3, 32), k(3.9, -270),
              k(4.8, -360, .out)],
        roll: [k(0, 0), k(0.2, 0), k(1.4, -34, .soft), k(2.75, 22, .soft), k(3.3, 22), k(3.9, 6),
               k(4.8, 0, .out)],
        x: [k(0, 0), k(1.4, -1.1, .soft), k(2.75, 1.1, .soft), k(4.8, 0)],
        scale: [k(0, 1), k(0.2, 1), k(1.4, 0.78, .soft), k(2.25, 0.9), k(3, 1.03), k(4.6, 1)],
        faces: [(0, .neutral), (0.75, .inspect), (2.55, .surprised), (3.75, .neutral)])

    static let busy = BotClip(
        name: "Busy", length: 5,
        yaw: [k(0, 0), k(0.5, 0), k(1.4, -20, .over), k(1.8, -19), k(2.6, 17, .soft), k(3.2, 0), k(5, 0)],
        pitch: [k(0, 0), k(0.5, 0), k(1.4, -11, .over), k(1.8, -17), k(2.6, -14, .soft), k(3.2, -24),
                k(3.5, -1, .out), k(4.1, -150), k(5, -360, .out)],
        roll: [k(0, 0), k(0.5, 0), k(1.4, -13, .over), k(2.6, 9, .soft), k(3.2, 0), k(5, 0)],
        y: [k(0, 0), k(3.2, 0.5), k(3.5, -1.6, .out), k(4.1, -1.2), k(5, 0)],
        blinks: [1.17],
        faces: [(0, .neutral), (1.85, .surprised), (4.9, .neutral)])

    static let wait = BotClip(
        name: "Wait", length: 1.6,
        pitch: [k(0, 16), k(1.6, 16)],
        y: [k(0, 0), k(0.28, -1.6, .up), k(0.56, 0, .down), k(1.6, 0)],
        squash: [k(0, 0), k(0.5, 0), k(0.62, 0.16, .out), k(0.9, 0, .over), k(1.6, 0)],
        blinks: [0.9, 1.2])

    // Hops that get smaller: squash on each landing, stretch in the air.
    static let happy = BotClip(
        name: "Happy", length: 2.6,
        pitch: [k(0, 0), k(0.6, 22, .soft), k(1.15, 16), k(1.97, 2), k(2.3, 0)],
        roll: [k(0, 0), k(0.6, 13, .soft), k(1.15, -19), k(1.97, -1), k(2.3, 0)],
        y: [k(0, 0), k(0.2, 0), k(0.42, -1.9, .up), k(0.66, 0, .down), k(0.88, -1.9, .up), k(1.12, 0, .down),
            k(1.3, -1.4, .up), k(1.5, 0, .down), k(1.62, -0.8, .up), k(1.75, 0, .down), k(1.84, -0.4, .up),
            k(1.93, 0, .down)],
        squash: [k(0, 0), k(0.08, 0), k(0.18, 0.1, .out), k(0.28, -0.09, .out), k(0.6, 0), k(0.68, 0.1, .out),
                 k(0.8, -0.06, .out), k(1.12, 0), k(1.16, 0.05, .out), k(1.3, -0.05, .out), k(1.72, 0)],
        scale: [k(0, 1), k(0.2, 0.88), k(2.1, 0.88), k(2.5, 1)],
        faces: [(0, .neutral), (0.3, .happy), (1.9, .neutral)])

    // Idle is mostly Breathe; Look sometimes, Spin rarely.
    static func pool(_ state: BotState) -> [BotClip] {
        switch state {
        case .idle: return [breathe, breathe, look, breathe, spin]
        case .working: return [rock, scan, busy]
        case .waiting: return [wait]
        case .done: return [happy]
        }
    }

    // Reduce Motion: one held pose per state. Blinks still come from the clips.
    static func still(_ state: BotState) -> BotPose {
        switch state {
        case .idle: return BotPose()
        case .working: return BotPose(pitch: 12 * .pi / 180, roll: -8 * .pi / 180, scale: 0.95)
        case .waiting: return BotPose(pitch: 16 * .pi / 180)
        case .done: return BotPose(scale: 0.88, face: .happy)
        }
    }
}

final class BotEngine {
    static let bridgeTime = 0.35 // eases the old pose into a new clip or state
    static let blinkTime = 0.26

    private(set) var state = BotState.idle
    private var order: [BotClip] = []
    private var index = 0
    private var clipStart = 0.0
    private var lastT: Double?
    private var bridgeFrom: BotPose?
    private var bridgeStart = 0.0
    private var blinkStart: Double?
    private var pendingFace: BotFace?
    private var face = BotFace.neutral
    private var pose: BotPose?
    private var seed: UInt64

    init(state: BotState = .idle, seed: UInt64 = 7, at now: Double = 0) {
        self.seed = seed
        set(state, at: now)
    }

    var clipName: String { order[index].name }

    // A seeded shuffle, so a test can name the clip that plays next.
    private func nextRandom() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(1 << 53)
    }

    func set(_ newState: BotState, at now: Double) {
        state = newState
        order = BotClips.pool(newState)
        for i in stride(from: order.count - 1, to: 0, by: -1) {
            order.swapAt(i, Int(nextRandom() * Double(i + 1)))
        }
        index = 0
        clipStart = now
        lastT = nil
        pendingFace = nil
        blinkStart = nil
        face = .neutral
        bridgeFrom = pose
        bridgeStart = now
    }

    // A state request from the app. Returns false when it changes nothing:
    // the same state, or Idle while Done plays (Done settles into Idle on its
    // own, and the poll sends Idle the tick after Done).
    @discardableResult
    func request(_ newState: BotState, at now: Double) -> Bool {
        guard newState != state else { return false }
        if state == .done, newState == .idle { return false }
        set(newState, at: now)
        return true
    }

    func blink(at now: Double) { blinkStart = now }

    func frame(at now: Double, reduceMotion: Bool) -> BotPose {
        var t = now - clipStart
        if t >= order[index].length {
            // Done plays once, then rests.
            if state == .done {
                set(.idle, at: now)
                return frame(at: now, reduceMotion: reduceMotion)
            }
            clipStart += order[index].length
            index += 1
            if index == order.count { set(state, at: clipStart) } // a fresh shuffle each round
            t = now - clipStart
            lastT = nil
            bridgeFrom = pose
            bridgeStart = now
        }
        let clip = order[index]
        var p: BotPose
        if reduceMotion {
            p = BotClips.still(state)
        } else {
            let rad = Double.pi / 180
            p = BotPose(yaw: value(clip.yaw, t, 0) * rad, pitch: value(clip.pitch, t, 0) * rad,
                        roll: value(clip.roll, t, 0) * rad, x: value(clip.x, t, 0), y: value(clip.y, t, 0),
                        squash: value(clip.squash, t, 0), scale: value(clip.scale, t, 1))
        }
        // Reduce Motion: no glide between poses, the new one shows at once.
        if reduceMotion { bridgeFrom = nil } else { applyBridge(&p, now: now) }

        // Blink events fire when the clip clock crosses them.
        if let last = lastT, clip.blinks.contains(where: { last < $0 && t >= $0 }) { blinkStart = now }
        lastT = t

        // A face change goes through a blink: shut, swap, open.
        let wanted = reduceMotion ? BotClips.still(state).face
            : clip.faces.last(where: { t >= $0.t })?.face ?? .neutral
        if wanted != face, pendingFace != wanted {
            pendingFace = wanted
            blinkStart = now
        }
        var lids = 1.0
        if let start = blinkStart {
            let q = (now - start) / Self.blinkTime
            if q >= 1 || q < 0 {
                blinkStart = nil
            } else if q < 0.45 {
                lids = 1 - 0.94 * CubicBezier.inOut(q / 0.45)
            } else {
                lids = 0.06 + 0.94 * CubicBezier.inOut((q - 0.45) / 0.55)
            }
            if q >= 0.45, let next = pendingFace {
                face = next
                pendingFace = nil
            }
        } else if let next = pendingFace {
            face = next
            pendingFace = nil
        }
        p.lids = lids
        p.face = face
        pose = p
        return p
    }

    private func value(_ keys: [BotKey], _ t: Double, _ fallback: Double) -> Double {
        keys.isEmpty ? fallback : sampleTrack(keys, at: t)
    }

    private func applyBridge(_ p: inout BotPose, now: Double) {
        guard let from = bridgeFrom else { return }
        let k = min(1, (now - bridgeStart) / Self.bridgeTime)
        let e = CubicBezier.inOut(k)
        // A full turn ends where it started: bridge the short way round, never unwind.
        func angle(_ a: Double, _ b: Double) -> Double {
            var d = (b - a).truncatingRemainder(dividingBy: 2 * .pi)
            if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
            return b - d * (1 - e)
        }
        func plain(_ a: Double, _ b: Double) -> Double { a + (b - a) * e }
        p.yaw = angle(from.yaw, p.yaw)
        p.pitch = angle(from.pitch, p.pitch)
        p.roll = angle(from.roll, p.roll)
        p.x = plain(from.x, p.x)
        p.y = plain(from.y, p.y)
        p.squash = plain(from.squash, p.squash)
        p.scale = plain(from.scale, p.scale)
        if k >= 1 { bridgeFrom = nil }
    }
}
