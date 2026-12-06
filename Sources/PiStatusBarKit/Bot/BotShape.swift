import CoreGraphics
import Foundation

// A pose as one path: the ball, with the eyes as holes in it (even-odd fill),
// so whatever is behind the ball shows through the eyes. The eyes sit on a
// sphere: they turn with the head, narrow as they face away, and vanish
// behind the ball.
enum BotShape {
    static let canvas = 22.0
    static let radius = 8.4
    // Eye size per face (width, height) and their place on the sphere.
    static func eyeSize(_ face: BotFace) -> (w: Double, h: Double) {
        face == .surprised ? (3.2, 3.9) : (2.5, 4.6)
    }
    static let eyeYaw = 0.36, eyePitch = 0.02

    // Built in top-down coordinates like the design, then flipped once for
    // AppKit's bottom-up layers.
    static func path(_ p: BotPose, flipped: Bool = true) -> CGPath {
        let path = CGMutablePath()
        let r = radius * p.scale, sx = 1 + p.squash, sy = 1 - p.squash
        // Squash is anchored at the bottom, so a landing flattens onto the floor.
        let cx = canvas / 2 + p.x, cy = canvas / 2 + p.y + r * (1 - sy)
        path.addEllipse(in: CGRect(x: cx - r * sx, y: cy - r * sy, width: 2 * r * sx, height: 2 * r * sy))

        let size = eyeSize(p.face)
        for side in [-1.0, 1.0] {
            let a = side * eyeYaw, b = eyePitch
            let v = rotate((sin(a) * cos(b), -sin(b), cos(a) * cos(b)), p)
            if v.z < 0.18 { continue } // rolled behind the ball
            let ex = cx + r * sx * v.x, ey = cy + r * sy * v.y
            // Foreshortening: the eye narrows as it turns away.
            let facing = max(0.25, v.z)
            let w = size.w * p.scale * (0.35 + 0.65 * facing)
            let h = size.h * p.scale * sy * (0.55 + 0.45 * facing)
            path.addLines(between: eye(ex, ey, w, p.face == .happy ? h : max(0.45, h * p.lids),
                                       angle: p.roll, face: p.face, side: side))
            path.closeSubpath()
        }
        guard flipped else { return path }
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: canvas)
        return path.copy(using: &flip) ?? path
    }

    // The badge on the top-right corner, in the same bottom-up layer space as
    // path(): a disc, and a glyph stroked on top of it.
    static let badgeCenter = CGPoint(x: 17.6, y: 17.6), badgeRadius = 4.2

    static func badgeDisc() -> CGPath {
        let c = badgeCenter, r = badgeRadius
        return CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
    }

    static func badgeGlyph(_ badge: BotBadge) -> CGPath {
        let p = CGMutablePath(), c = badgeCenter
        switch badge {
        case .attention: // a bar and a dot
            p.move(to: CGPoint(x: c.x, y: c.y + 2.4)); p.addLine(to: CGPoint(x: c.x, y: c.y - 0.3))
            p.move(to: CGPoint(x: c.x, y: c.y - 1.9)); p.addLine(to: CGPoint(x: c.x, y: c.y - 2.0))
        case .done: // a tick
            p.move(to: CGPoint(x: c.x - 2.0, y: c.y + 0.1))
            p.addLine(to: CGPoint(x: c.x - 0.6, y: c.y - 1.4))
            p.addLine(to: CGPoint(x: c.x + 2.1, y: c.y + 1.7))
        }
        return p
    }

    // Pitch about x, then yaw about y, then roll about z.
    static func rotate(_ v: (x: Double, y: Double, z: Double), _ p: BotPose) -> (x: Double, y: Double, z: Double) {
        var (x, y, z) = v
        (y, z) = (y * cos(p.pitch) - z * sin(p.pitch), y * sin(p.pitch) + z * cos(p.pitch))
        (x, z) = (x * cos(p.yaw) + z * sin(p.yaw), -x * sin(p.yaw) + z * cos(p.yaw))
        (x, y) = (x * cos(p.roll) - y * sin(p.roll), x * sin(p.roll) + y * cos(p.roll))
        return (x, y, z)
    }

    // One eye as a polygon: a capsule, a narrowed capsule (inspect), or an
    // upward arc (happy), turned with the head's roll.
    static func eye(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double,
                    angle: Double, face: BotFace, side: Double) -> [CGPoint] {
        var points: [CGPoint] = []
        let ca = cos(angle), sa = sin(angle)
        func put(_ u: Double, _ v: Double) { points.append(CGPoint(x: cx + u * ca - v * sa, y: cy + u * sa + v * ca)) }
        if face == .happy {
            let outer = max(1.6, w * 0.78), inner = outer - 1.15, drop = outer * 0.3
            for i in 0...10 { let t = Double.pi + Double(i) * .pi / 10; put(outer * cos(t), outer * sin(t) + drop) }
            for i in (0...10).reversed() { let t = Double.pi + Double(i) * .pi / 10; put(inner * cos(t), inner * sin(t) + drop) }
            return points
        }
        let height = face == .inspect && side < 0 ? h * 0.55 : h // one eye narrowed
        let r = min(w, height) / 2, hx = w / 2 - r, hy = height / 2 - r
        // Rounded rectangle, corner by corner: a capsule when one side is all radius.
        for (ux, uy, start) in [(hx, -hy, -Double.pi / 2), (hx, hy, 0), (-hx, hy, Double.pi / 2), (-hx, -hy, Double.pi)] {
            for i in 0...4 { let t = start + Double(i) * .pi / 8; put(ux + r * cos(t), uy + r * sin(t)) }
        }
        return points
    }
}
