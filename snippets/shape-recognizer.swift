import CoreGraphics

/// Curated excerpt: "hold to shape". Draw a stroke, keep the pen still for about half a
/// second, and it snaps to a clean line, arrow, rectangle, ellipse, triangle or diamond —
/// while the finger or Apple Pencil is still down, with a haptic tick.
///
/// Pure geometry, no ML model: the stroke is resampled to equal spacing, then a closure
/// test, corner detection (Ramer–Douglas–Peucker plus clean-up of close and flat corners)
/// and fit errors decide. Scribbles, curves and handwriting are deliberately "no shape".
enum RecognizedShape: Equatable {
    case line(CGPoint, CGPoint)
    case arrow(CGPoint, CGPoint)                 // shaft start → tip
    case rectangle(CGRect, angle: Double)        // angle snaps to 0 near an axis
    case ellipse(CGRect, angle: Double)
    case diamond(CGRect)
    case polygon([CGPoint])                      // triangles, other quadrilaterals
}

enum ShapeRecognizer {
    static let sampleCount = 64
    /// Rotations closer than this to an axis snap to it (radians).
    static let axisSnap = 12 * Double.pi / 180

    static func recognize(_ input: [CGPoint]) -> RecognizedShape? {
        var points: [CGPoint] = []
        for p in input where points.last.map({ $0.distance(to: p) > 0.01 }) ?? true { points.append(p) }
        guard points.count >= 2 else { return nil }
        let length = pathLength(points)
        let box = bounds(points)
        guard length >= 8, hypot(box.width, box.height) >= 6 else { return nil }
        let path = resample(points, count: sampleCount)

        if points[0].distance(to: points[points.count - 1]) < 0.2 * length {
            let loop = closingLoop(path)
            // The trimmed loop must still close: a spiral ends near its start but never meets it.
            guard loop.count > 3, loop[0].distance(to: loop[loop.count - 1]) < 0.2 * pathLength(loop) else { return nil }
            return closedShape(loop, diagonal: hypot(box.width, box.height))
        }
        return line(path, length: length) ?? arrow(path, length: length)
    }

    /// Straight enough: the chord is ≥ 85 % of the drawn length and nothing strays more
    /// than 7 % of it (at least 2 pt) from the chord.
    private static func line(_ path: [CGPoint], length: CGFloat) -> RecognizedShape? {
        let a = path[0], b = path[path.count - 1]
        let chord = a.distance(to: b)
        guard chord >= 0.85 * length else { return nil }
        let deviation = path.reduce(0) { max($0, Geometry.distance(from: $1, toSegment: a, b)) }
        return deviation <= max(0.07 * chord, 2) ? .line(a, b) : nil
    }

    // arrow(_:length:), closingLoop(_:), closedShape(_:diagonal:) and helpers omitted.
}
