// Draw: a deterministic port of the rough.js line generator
//
// What it is: the generator behind Draw's hand-drawn look, a Swift port of rough.js including its Lehmer PRNG.
//
// Why it is interesting: every element stores a seed, so the wobble is the same on every redraw, export (PNG, SVG, PDF),
// Quick Look thumbnail and collaborator's screen. Without it, shapes would shimmer while panning.
//
// Excerpt, trimmed for reading.

import SwiftUI

/// Curated excerpt: Draw's hand-drawn look is a Swift port of the rough.js algorithm.
/// Every element stores a seed, so its wobble is identical on every redraw, export,
/// device and collaborator, the sketch never "shimmers" while you pan or zoom.

/// Deterministic PRNG (the same Lehmer LCG rough.js uses).
struct RoughRandom {
    private var state: Int

    init(seed: Int) { state = max(1, abs(seed) % 2_147_483_647) }

    mutating func next() -> Double {
        state = (48271 * state) % 2_147_483_647
        return Double(state) / 2_147_483_648
    }
}

struct RoughGenerator {
    var rng: RoughRandom
    let roughness: Double
    let bowing: Double = 1
    let maxOffset: Double = 2

    private mutating func offset(_ x: Double, gain: Double) -> Double {
        roughness * gain * (rng.next() * 2 * x - x)
    }

    /// One sketchy stroke from `a` to `b`: a cubic curve with a slight bow and jittered
    /// end points. Long lines wobble proportionally less, like a real pen.
    mutating func line(_ path: inout Path, _ a: CGPoint, _ b: CGPoint, overlay: Bool) {
        let lengthSq = pow(a.x - b.x, 2) + pow(a.y - b.y, 2)
        let length = sqrt(lengthSq)
        let gain: Double = length < 200 ? 1 : (length > 500 ? 0.4 : -0.0016668 * length + 1.233334)
        var off = maxOffset
        if off * off * 100 > lengthSq { off = length / 10 }
        let r = overlay ? off / 2 : off
        let diverge = 0.2 + rng.next() * 0.2
        let midX = offset(bowing * maxOffset * (b.y - a.y) / 200, gain: gain)
        let midY = offset(bowing * maxOffset * (a.x - b.x) / 200, gain: gain)

        path.move(to: CGPoint(x: a.x + offset(r, gain: gain), y: a.y + offset(r, gain: gain)))
        let c1 = CGPoint(x: midX + a.x + (b.x - a.x) * diverge + offset(r, gain: gain),
                         y: midY + a.y + (b.y - a.y) * diverge + offset(r, gain: gain))
        let c2 = CGPoint(x: midX + a.x + 2 * (b.x - a.x) * diverge + offset(r, gain: gain),
                         y: midY + a.y + 2 * (b.y - a.y) * diverge + offset(r, gain: gain))
        path.addCurve(to: CGPoint(x: b.x + offset(r, gain: gain), y: b.y + offset(r, gain: gain)),
                      control1: c1, control2: c2)
    }

    /// Two overlapping passes, the signature hand-drawn look.
    mutating func strokeLine(_ path: inout Path, _ a: CGPoint, _ b: CGPoint) {
        line(&path, a, b, overlay: false)
        line(&path, a, b, overlay: true)
    }
}
