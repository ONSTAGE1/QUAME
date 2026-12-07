import Foundation

/// A shape used to build a retouching mask. Coordinates are normalised to
/// the image (origin top-left). Shapes are drawn in order; a subtracting
/// shape cuts a hole in what was drawn before it.
public enum MaskShape: Equatable, Sendable {
    case polygon([MaskMath.Point], subtract: Bool)
    /// Radii are fractions of the image width and height respectively.
    case ellipse(center: MaskMath.Point, radiusX: Double, radiusY: Double, subtract: Bool)
    /// `radius` is a fraction of the image's longest edge.
    case stroke([MaskMath.Point], radius: Double)
    /// A stroke that removes coverage drawn before it.
    case eraseStroke([MaskMath.Point], radius: Double)

    /// Whether a normalised point lies inside this single shape.
    /// `aspect` is image width ÷ height (needed for strokes).
    public func contains(_ p: MaskMath.Point, aspect: Double = 1) -> Bool {
        switch self {
        case .polygon(let points, _):
            return FaceGeometry.polygonContains(points, p)
        case .ellipse(let center, let rx, let ry, _):
            guard rx > 0, ry > 0 else { return false }
            let dx = (p.x - center.x) / rx, dy = (p.y - center.y) / ry
            return dx * dx + dy * dy <= 1
        case .stroke(let points, let radius), .eraseStroke(let points, let radius):
            // Work in units of the longest edge so the brush is round.
            let sx = aspect >= 1 ? 1 : aspect, sy = aspect >= 1 ? 1 / aspect : 1
            func scaled(_ q: MaskMath.Point) -> MaskMath.Point { .init(x: q.x * sx, y: q.y * sy) }
            let target = scaled(p)
            guard let first = points.first else { return false }
            if points.count == 1 { return FaceGeometry.distance(scaled(first), target) <= radius }
            for index in 1..<points.count
            where FaceGeometry.distanceToSegment(target, scaled(points[index - 1]), scaled(points[index])) <= radius {
                return true
            }
            return false
        }
    }

    public var isSubtracting: Bool {
        switch self {
        case .polygon(_, let subtract), .ellipse(_, _, _, let subtract): return subtract
        case .stroke: return false
        case .eraseStroke: return true
        }
    }
}

/// Facial landmarks in normalised image coordinates (origin top-left).
public struct FaceLandmarks: Equatable, Sendable {
    public var box: CropRect
    /// The jaw line from one side of the face, round the chin, to the other.
    public var contour: [MaskMath.Point]
    public var leftEye: [MaskMath.Point]
    public var rightEye: [MaskMath.Point]
    public var leftBrow: [MaskMath.Point]
    public var rightBrow: [MaskMath.Point]
    public var outerLips: [MaskMath.Point]
    public var innerLips: [MaskMath.Point]
    public var nose: [MaskMath.Point]

    public init(box: CropRect, contour: [MaskMath.Point], leftEye: [MaskMath.Point], rightEye: [MaskMath.Point],
                leftBrow: [MaskMath.Point], rightBrow: [MaskMath.Point], outerLips: [MaskMath.Point],
                innerLips: [MaskMath.Point], nose: [MaskMath.Point]) {
        self.box = box
        self.contour = contour
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.leftBrow = leftBrow
        self.rightBrow = rightBrow
        self.outerLips = outerLips
        self.innerLips = innerLips
        self.nose = nose
    }
}

/// Builds retouching regions from facial landmarks. Pure geometry, so the
/// regions can be tested without any imaging framework.
public enum FaceGeometry {
    typealias Point = MaskMath.Point

    static func distance(_ a: Point, _ b: Point) -> Double { hypot(a.x - b.x, a.y - b.y) }

    static func distanceToSegment(_ p: Point, _ a: Point, _ b: Point) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(p, a) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return distance(p, Point(x: a.x + t * dx, y: a.y + t * dy))
    }

    public static func polygonContains(_ polygon: [MaskMath.Point], _ p: MaskMath.Point) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    public static func centroid(_ points: [MaskMath.Point]) -> MaskMath.Point {
        guard !points.isEmpty else { return .init(x: 0, y: 0) }
        return .init(x: points.map(\.x).reduce(0, +) / Double(points.count),
                     y: points.map(\.y).reduce(0, +) / Double(points.count))
    }

    /// Scales a polygon about its centroid.
    public static func expanded(_ points: [MaskMath.Point], by factor: Double) -> [MaskMath.Point] {
        let c = centroid(points)
        return points.map { .init(x: c.x + ($0.x - c.x) * factor, y: c.y + ($0.y - c.y) * factor) }
    }

    static func bounds(_ points: [Point]) -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        guard let first = points.first else { return nil }
        var result = (first.x, first.y, first.x, first.y)
        for p in points {
            result = (min(result.0, p.x), min(result.1, p.y), max(result.2, p.x), max(result.3, p.y))
        }
        return result
    }

    /// The outline of the face including the forehead. Vision's contour only
    /// follows the jaw, so the forehead is estimated as an arch above the brows.
    public static func faceOutline(_ face: FaceLandmarks) -> [MaskMath.Point] {
        guard face.contour.count >= 3, let start = face.contour.first, let end = face.contour.last else { return [] }
        let chinY = face.contour.map(\.y).max() ?? start.y
        let browTop = (face.leftBrow + face.rightBrow).map(\.y).min() ?? min(start.y, end.y)
        let foreheadTop = browTop - 0.45 * max(chinY - browTop, 0)
        var outline = face.contour
        // Arch from the end of the jaw line back over the forehead to its start.
        let steps = 12
        for step in 1..<steps {
            let t = Double(step) / Double(steps)
            let baseY = end.y + (start.y - end.y) * t
            outline.append(.init(x: end.x + (start.x - end.x) * t,
                                 y: baseY - sin(.pi * t) * max(baseY - foreheadTop, 0)))
        }
        return outline
    }

    /// Skin: the face outline with eyes, brows, lips and nostrils cut out.
    public static func skinShapes(_ face: FaceLandmarks) -> [MaskShape] {
        let outline = faceOutline(face)
        guard !outline.isEmpty else { return [] }
        var shapes: [MaskShape] = [.polygon(outline, subtract: false)]
        for eye in [face.leftEye, face.rightEye] where eye.count >= 3 {
            shapes.append(.polygon(expanded(eye, by: 1.6), subtract: true))
        }
        for brow in [face.leftBrow, face.rightBrow] where brow.count >= 3 {
            shapes.append(.polygon(expanded(brow, by: 1.25), subtract: true))
        }
        if face.outerLips.count >= 3 { shapes.append(.polygon(expanded(face.outerLips, by: 1.1), subtract: true)) }
        if let nostrils = nostrilEllipse(face) { shapes.append(nostrils) }
        return shapes
    }

    /// The nostrils sit at the bottom of the nose outline. They are dark
    /// spots that blemish removal must leave alone.
    static func nostrilEllipse(_ face: FaceLandmarks) -> MaskShape? {
        guard let b = bounds(face.nose) else { return nil }
        let width = b.maxX - b.minX, height = b.maxY - b.minY
        return .ellipse(center: .init(x: (b.minX + b.maxX) / 2, y: b.maxY - height * 0.12),
                        radiusX: width * 0.55, radiusY: max(height * 0.2, 0.002), subtract: true)
    }

    public static func eyeShapes(_ face: FaceLandmarks) -> [MaskShape] {
        [face.leftEye, face.rightEye].filter { $0.count >= 3 }.map { .polygon(expanded($0, by: 1.15), subtract: false) }
    }

    /// An ellipse just below each eye, where dark circles appear.
    public static func underEyeShapes(_ face: FaceLandmarks) -> [MaskShape] {
        [face.leftEye, face.rightEye].compactMap { eye in
            guard let b = bounds(eye) else { return nil }
            let width = b.maxX - b.minX, height = max(b.maxY - b.minY, width * 0.25)
            return .ellipse(center: .init(x: (b.minX + b.maxX) / 2, y: b.maxY + height * 0.9),
                            radiusX: width * 0.62, radiusY: height * 0.8, subtract: false)
        }
    }

    public static func lipShapes(_ face: FaceLandmarks) -> [MaskShape] {
        guard face.outerLips.count >= 3 else { return [] }
        var shapes: [MaskShape] = [.polygon(face.outerLips, subtract: false)]
        if face.innerLips.count >= 3 { shapes.append(.polygon(face.innerLips, subtract: true)) }
        return shapes
    }

    /// The opening between the lips, where teeth show.
    public static func teethShapes(_ face: FaceLandmarks) -> [MaskShape] {
        face.innerLips.count >= 3 ? [.polygon(face.innerLips, subtract: false)] : []
    }

    public static func browShapes(_ face: FaceLandmarks, expansion: Double) -> [MaskShape] {
        [face.leftBrow, face.rightBrow].filter { $0.count >= 3 }
            .map { .polygon(expanded($0, by: expansion), subtract: false) }
    }

    /// A generous ellipse around the head and hair.
    public static func headShape(_ face: FaceLandmarks, reach: Double) -> MaskShape {
        let scale = 1.3 + reach
        return .ellipse(center: .init(x: face.box.x + face.box.width / 2,
                                      y: face.box.y + face.box.height * 0.35),
                        radiusX: face.box.width * scale, radiusY: face.box.height * scale, subtract: false)
    }

    /// The lowest point of the chin, used to separate clothing from the head.
    public static func chinY(_ face: FaceLandmarks) -> Double {
        face.contour.map(\.y).max() ?? (face.box.y + face.box.height)
    }

    /// Whether a point is covered by a list of shapes drawn in order.
    public static func coverage(_ shapes: [MaskShape], at p: MaskMath.Point, aspect: Double = 1) -> Bool {
        var covered = false
        for shape in shapes where shape.contains(p, aspect: aspect) {
            covered = !shape.isSubtracting
        }
        return covered
    }
}
