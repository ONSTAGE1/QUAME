import Foundation

/// A smooth, monotone tone curve through control points (Fritsch–Carlson
/// monotone cubic interpolation), sampled into a lookup table.
public struct ToneCurve: Sendable {
    public static let tableSize = 256
    public let table: [Float]
    public let isIdentity: Bool

    public init(points: [CurvePoint]) {
        let knots = ToneCurve.normalisedKnots(points)
        if points.isEmpty || knots.allSatisfy({ abs($0.x - $0.y) < 1e-9 }) {
            isIdentity = true
            table = (0..<ToneCurve.tableSize).map { Float($0) / Float(ToneCurve.tableSize - 1) }
            return
        }
        isIdentity = false
        let n = knots.count
        var slopes = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            slopes[i] = (knots[i + 1].y - knots[i].y) / (knots[i + 1].x - knots[i].x)
        }
        var tangents = [Double](repeating: 0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                tangents[i] = slopes[i - 1] * slopes[i] <= 0 ? 0 : (slopes[i - 1] + slopes[i]) / 2
            }
        }
        for i in 0..<(n - 1) {
            if slopes[i] == 0 {
                tangents[i] = 0
                tangents[i + 1] = 0
            } else {
                let a = tangents[i] / slopes[i]
                let b = tangents[i + 1] / slopes[i]
                let sum = a * a + b * b
                if sum > 9 {
                    let t = 3 / sum.squareRoot()
                    tangents[i] = t * a * slopes[i]
                    tangents[i + 1] = t * b * slopes[i]
                }
            }
        }
        var result = [Float](repeating: 0, count: ToneCurve.tableSize)
        var segment = 0
        for index in 0..<ToneCurve.tableSize {
            let x = Double(index) / Double(ToneCurve.tableSize - 1)
            while segment < n - 2 && x > knots[segment + 1].x { segment += 1 }
            let h = knots[segment + 1].x - knots[segment].x
            let t = min(max((x - knots[segment].x) / h, 0), 1)
            let t2 = t * t, t3 = t2 * t
            let y = (2 * t3 - 3 * t2 + 1) * knots[segment].y
                + (t3 - 2 * t2 + t) * h * tangents[segment]
                + (-2 * t3 + 3 * t2) * knots[segment + 1].y
                + (t3 - t2) * h * tangents[segment + 1]
            result[index] = Float(min(max(y, 0), 1))
        }
        table = result
    }

    /// Sorted, clamped control points with end points added when missing.
    static func normalisedKnots(_ points: [CurvePoint]) -> [CurvePoint] {
        var knots = points
            .map { CurvePoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            .sorted { $0.x < $1.x }
        var unique: [CurvePoint] = []
        for knot in knots where unique.last.map({ knot.x - $0.x > 1e-4 }) ?? true {
            unique.append(knot)
        }
        knots = unique
        if knots.first.map({ $0.x > 1e-4 }) ?? true { knots.insert(CurvePoint(x: 0, y: 0), at: 0) }
        if knots.last.map({ $0.x < 1 - 1e-4 }) ?? true { knots.append(CurvePoint(x: 1, y: 1)) }
        return knots
    }

    public func evaluate(_ x: Float) -> Float {
        let position = min(max(x, 0), 1) * Float(ToneCurve.tableSize - 1)
        let lower = Int(position)
        let upper = min(lower + 1, ToneCurve.tableSize - 1)
        let fraction = position - Float(lower)
        return table[lower] + (table[upper] - table[lower]) * fraction
    }
}
