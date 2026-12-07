import Foundation
import simd

extension PondScene {
    /// One koi, seen from above: a jointed spine that trails the nose, with the body, the tail fan
    /// and the fins drawn around it as plain shapes, so the fish curves through its turns and reads
    /// cleanly at any heading. Only its colour pattern comes from the art.
    public final class Koi {
        public enum Swim {
            /// Roams the pond in kicks and glides, steering clear of its edges and of other koi.
            case wander
            /// Crosses the pond once, left to right (1) or right to left (-1).
            case pass(direction: Float)
        }

        public let kind: KoiKind
        /// Nose to tail tip, in points.
        public let length: Float
        /// The nose, in points.
        public var x: Float
        public var y: Float
        public var heading: Float
        /// Cruising speed, points a second.
        public var speed: Float
        public var swim: Swim
        /// Wider than life (1) for small koi, which need the cells.
        public var girth: Float

        static let segments = 10
        /// Where the body ends and only the tail fin goes on, as a share of the length.
        static let bodyEnd: Float = 0.76

        /// Each segment's direction, nose to tail, before the swimming wave.
        var angle: [Float]
        /// The spine: `segments + 1` points, nose first.
        var joint: [SIMD2<Float>]
        var velocity: Float
        /// How hard the tail is working, 0...1.
        var thrust: Float = 0.1
        var phase: Float
        var depth: Float = 0.3
        var turn: Float = 0
        var kickUntil: Float = 0
        var nextKick: Float = 0
        var startledUntil: Float = 0
        var fleeFrom = SIMD2<Float>(0, 0)
        let seed: Int32
        var t: Float
        var level = 0
        /// Large enough, in cells, for eyes and the small rear fins.
        var detailed = true
        var eyeRadius: Float = 2
        var eyes = (SIMD2<Float>(0, 0), SIMD2<Float>(0, 0))
        /// How far the side fins are swept out: wide while gliding, folded back while kicking.
        var finSpread: Float = 0.9
        var lo = SIMD2<Float>(0, 0)
        var hi = SIMD2<Float>(0, 0)

        public init(kind: KoiKind, length: Float, x: Float, y: Float, heading: Float, speed: Float,
                    swim: Swim = .wander, girth: Float = 1, seed: Int32) {
            self.kind = kind
            self.length = length
            self.x = x
            self.y = y
            self.heading = heading
            self.speed = speed
            self.swim = swim
            self.girth = girth
            self.seed = seed
            velocity = speed * 0.6
            phase = Float(seed % 7)
            t = Float(seed % 50)
            angle = [Float](repeating: heading, count: Self.segments)
            joint = [SIMD2<Float>](repeating: SIMD2(x, y), count: Self.segments + 1)
            pose()
        }

        /// Gone past the pond's far edge, tail and all.
        public func hasCrossed(width: Float) -> Bool {
            guard case let .pass(direction) = swim else { return false }
            return direction > 0 ? x > width + length * 1.05 : x < -length * 1.05
        }

        var nose: SIMD2<Float> { SIMD2(x, y) }

        // MARK: Pose

        /// Lets each segment swing round after the one ahead of it, the faster the fish moves, so the
        /// body trails through a turn and straightens out of it.
        func trail(_ dt: Float) {
            let n = Self.segments, rate = max(velocity, 14) / (length / Float(n)) * 2.4
            let k = 1 - exp(-dt * rate)
            angle[0] = heading
            for i in 1..<n {
                let d = angle[i - 1] - angle[i]
                angle[i] += atan2(sin(d), cos(d)) * k
            }
        }

        /// Lays the spine out from the nose: the trailing angles plus the swimming wave, which
        /// grows toward the tail and with how hard the fish is working.
        func pose() {
            let n = Self.segments, seg = length / Float(n), work = 0.18 + 0.82 * thrust
            joint[0] = SIMD2(x, y)
            for i in 0..<n {
                let along = Float(i) / Float(n - 1)
                // The head yaws a little against the tail.
                let wave = i == 0 ? -0.07 * sin(phase - 1) : 0.5 * pow(along, 1.6) * sin(phase - 0.6 * Float(i))
                let a = angle[i] + work * wave
                joint[i + 1] = joint[i] - seg * SIMD2(cos(a), sin(a))
            }
            lo = joint[0]
            hi = joint[0]
            for p in joint {
                lo = simd_min(lo, p)
                hi = simd_max(hi, p)
            }
            let margin = length * 0.27 * max(1, girth)
            lo -= SIMD2(margin, margin)
            hi += SIMD2(margin, margin)
            finSpread = 0.95 - 0.6 * thrust + 0.1 * sin(phase * 0.5)
            // Eyes sit on the sides of the head.
            let u: Float = 0.06, f = u * Float(n), i = Int(f), s = f - Float(i)
            let a = joint[i], ab = joint[i + 1] - a, centre = a + ab * s
            let normal = simd_normalize(SIMD2(-ab.y, ab.x)) * (Self.halfWidth(u) * length * girth * 0.74)
            eyes = (centre + normal, centre - normal)
        }

        // MARK: Shape

        /// Half the body's width at `u` along it (0 at the nose), as a share of the length: a blunt
        /// head, widest at the shoulders, tapering to the tail's root.
        static func halfWidth(_ u: Float) -> Float {
            guard u > 0, u < bodyEnd else { return 0 }
            let widest: Float = 0.118
            if u < 0.17 { return widest * pow(sin(.pi / 2 * u / 0.17), 0.45) }
            let t = (u - 0.17) / (bodyEnd - 0.17)
            return widest * (1 - 0.85 * pow(t, 1.7))
        }

        enum Part {
            case none
            /// On the body: how far along it, and how far across (-1...1).
            case body(along: Float, across: Float)
            /// On a fin: its inner, denser half, or its thin outer half.
            case fin(inner: Bool)
            case eye
        }

        /// What of the koi covers a point.
        func part(at p: SIMD2<Float>) -> Part {
            guard p.x >= lo.x, p.x <= hi.x, p.y >= lo.y, p.y <= hi.y else { return .none }
            // The nearest point of the spine gives the place along the body and across it.
            let n = Self.segments
            var best = Float.infinity, u: Float = 0, v: Float = 0
            for i in 0..<n {
                let a = joint[i], ab = joint[i + 1] - a, ap = p - a
                let s = min(1, max(0, simd_dot(ap, ab) / simd_length_squared(ab)))
                let d2 = simd_length_squared(ap - ab * s)
                if d2 < best {
                    best = d2
                    u = (Float(i) + s) / Float(n)
                    v = d2.squareRoot() * (ab.x * ap.y - ab.y * ap.x < 0 ? -1 : 1)
                }
            }
            let L = length, side = abs(v), half = Self.halfWidth(u) * L * girth
            if side <= half {
                if detailed, simd_distance_squared(p, eyes.0) < eyeRadius * eyeRadius
                    || simd_distance_squared(p, eyes.1) < eyeRadius * eyeRadius { return .eye }
                return .body(along: u, across: v / half)
            }
            // The tail: a fan that opens from the root, forked at the end.
            if u > 0.7, u < 0.995 {
                let t = (u - 0.7) / 0.3
                let fan = L * (0.014 + 0.1 * pow(t, 1.25)) * girth
                let fork = t > 0.62 ? L * 0.085 * (t - 0.62) / 0.38 * girth : 0
                if side <= fan, side >= fork { return .fin(inner: t < 0.5) }
            }
            // The side fins, swept back from the shoulders; smaller ones behind the belly.
            if let fin = Self.sideFin(u: u, side: side, root: 0.2, reach: 0.2, half: 0.056, spread: finSpread, L: L, girth: girth) {
                return .fin(inner: fin)
            }
            if detailed, let fin = Self.sideFin(u: u, side: side, root: 0.5, reach: 0.09, half: 0.03, spread: 0.6, L: L, girth: girth) {
                return .fin(inner: fin)
            }
            return .none
        }

        /// An oval fin rooted on the body's edge at `root`, pointing back and out by `spread` radians.
        /// Returns whether the point is in its inner half, or nil if it is off the fin.
        private static func sideFin(u: Float, side: Float, root: Float, reach: Float, half: Float, spread: Float,
                                    L: Float, girth: Float) -> Bool? {
            let back = (u - root) * L, out = side - halfWidth(root) * L * girth * 0.8
            let along = back * cos(spread) + out * sin(spread), across = -back * sin(spread) + out * cos(spread)
            let r = reach * L * 0.5, h = half * L * girth
            let e = (along - r) / r, f = across / h
            guard e * e + f * f <= 1 else { return nil }
            return along < r
        }
    }
}
