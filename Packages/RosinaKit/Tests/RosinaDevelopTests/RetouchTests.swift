import XCTest
@testable import RosinaDevelop

private typealias P = MaskMath.Point

/// A simple frontal face: jaw from (0.3, 0.4) round the chin at y = 0.7 to (0.7, 0.4).
private func sampleFace() -> FaceLandmarks {
    func oval(cx: Double, cy: Double, rx: Double, ry: Double) -> [P] {
        (0..<8).map { i in
            let a = Double(i) / 8 * 2 * .pi
            return P(x: cx + cos(a) * rx, y: cy + sin(a) * ry)
        }
    }
    let jaw: [P] = (0...10).map { i in
        let a = Double(i) / 10 * .pi            // 0 ... π: left side, chin, right side
        return P(x: 0.5 - cos(a) * 0.2, y: 0.4 + sin(a) * 0.3)
    }
    return FaceLandmarks(
        box: CropRect(x: 0.3, y: 0.25, width: 0.4, height: 0.45),
        contour: jaw,
        leftEye: oval(cx: 0.42, cy: 0.40, rx: 0.035, ry: 0.012),
        rightEye: oval(cx: 0.58, cy: 0.40, rx: 0.035, ry: 0.012),
        leftBrow: oval(cx: 0.42, cy: 0.36, rx: 0.045, ry: 0.008),
        rightBrow: oval(cx: 0.58, cy: 0.36, rx: 0.045, ry: 0.008),
        outerLips: oval(cx: 0.5, cy: 0.58, rx: 0.06, ry: 0.022),
        innerLips: oval(cx: 0.5, cy: 0.58, rx: 0.04, ry: 0.008),
        nose: oval(cx: 0.5, cy: 0.48, rx: 0.03, ry: 0.05))
}

final class RetouchSettingsTests: XCTestCase {
    func testDefaultsSparseStorageAndCoding() throws {
        var retouch = RetouchSettings()
        XCTAssertTrue(retouch.isDefault)
        XCTAssertEqual(retouch[.skinSmoothing], 0)
        XCTAssertEqual(retouch[.flyawayReach], 40)             // non-zero default
        retouch[.skinSmoothing] = 35
        retouch[.objectRemoval] = [BrushStroke(points: [CurvePoint(x: 0.1, y: 0.2)], radius: 0.02)]
        XCTAssertFalse(retouch.isDefault)
        XCTAssertTrue(retouch.isActive(Retouching.portrait))
        XCTAssertFalse(retouch.isActive(Retouching.hair))       // reach alone does nothing
        retouch[.skinSmoothing] = 0
        retouch[.objectRemoval] = []
        XCTAssertTrue(retouch.isDefault)

        XCTAssertEqual(Set(Retouching.all.map(\.id)).count, Retouching.all.count)
        for descriptor in Retouching.all { XCTAssertTrue(descriptor.range.contains(descriptor.defaultValue)) }
    }

    func testRetouchIsPartOfEditSettingsAndOlderDocumentsStillLoad() throws {
        var settings = EditSettings()
        settings.retouch[.wrinkleReduction] = 60
        settings.retouch.background.kind = .color
        XCTAssertFalse(settings.isDefault)
        let decoded = try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
        // A Phase 2 document has no "retouch" key.
        let old = try JSONDecoder().decode(EditSettings.self, from: Data(#"{"values":{"contrast":10}}"#.utf8))
        XCTAssertTrue(old.retouch.isDefault)

        // Retouching is undoable like any other edit.
        var history = EditHistory()
        history.record("Wrinkles", settings)
        XCTAssertEqual(history.undo(), EditSettings())
        XCTAssertEqual(history.redo()?.retouch[.wrinkleReduction], 60)
    }
}

final class FaceGeometryTests: XCTestCase {
    func testPolygonAndStrokeContainment() {
        let square = [P(x: 0, y: 0), P(x: 1, y: 0), P(x: 1, y: 1), P(x: 0, y: 1)]
        XCTAssertTrue(FaceGeometry.polygonContains(square, P(x: 0.5, y: 0.5)))
        XCTAssertFalse(FaceGeometry.polygonContains(square, P(x: 1.5, y: 0.5)))
        XCTAssertEqual(FaceGeometry.centroid(square), P(x: 0.5, y: 0.5))
        let grown = FaceGeometry.expanded(square, by: 2)
        XCTAssertEqual(grown[0], P(x: -0.5, y: -0.5))

        // A brush stroke is round in pixels even on a 3:2 image.
        let stroke = MaskShape.stroke([P(x: 0.5, y: 0.5)], radius: 0.1)
        XCTAssertTrue(stroke.contains(P(x: 0.59, y: 0.5), aspect: 1.5))     // 0.09 of the long edge
        XCTAssertTrue(stroke.contains(P(x: 0.5, y: 0.64), aspect: 1.5))     // 0.14 × (1/1.5) = 0.093
        XCTAssertFalse(stroke.contains(P(x: 0.5, y: 0.66), aspect: 1.5))    // 0.16 × (1/1.5) = 0.107
        let line = MaskShape.stroke([P(x: 0.2, y: 0.5), P(x: 0.8, y: 0.5)], radius: 0.05)
        XCTAssertTrue(line.contains(P(x: 0.5, y: 0.54), aspect: 1))
        XCTAssertFalse(line.contains(P(x: 0.5, y: 0.56), aspect: 1))
        XCTAssertFalse(line.contains(P(x: 0.9, y: 0.5), aspect: 1))
    }

    func testSkinCoversCheeksAndForeheadButNotEyesBrowsLipsNostrilsOrBackground() {
        let face = sampleFace()
        let skin = FaceGeometry.skinShapes(face)
        func isSkin(_ x: Double, _ y: Double) -> Bool { FaceGeometry.coverage(skin, at: P(x: x, y: y)) }
        XCTAssertTrue(isSkin(0.38, 0.50))       // cheek
        XCTAssertTrue(isSkin(0.62, 0.50))       // other cheek
        XCTAssertTrue(isSkin(0.50, 0.30))       // forehead, above the brows (estimated arch)
        XCTAssertTrue(isSkin(0.50, 0.66))       // chin
        XCTAssertFalse(isSkin(0.42, 0.40))      // left eye
        XCTAssertFalse(isSkin(0.58, 0.36))      // right brow
        XCTAssertFalse(isSkin(0.50, 0.58))      // lips
        XCTAssertFalse(isSkin(0.50, 0.525))     // nostrils
        XCTAssertFalse(isSkin(0.50, 0.80))      // below the chin
        XCTAssertFalse(isSkin(0.10, 0.50))      // background
        XCTAssertFalse(isSkin(0.50, 0.10))      // well above the forehead
    }

    func testFeatureRegions() {
        let face = sampleFace()
        func covered(_ shapes: [MaskShape], _ x: Double, _ y: Double) -> Bool {
            FaceGeometry.coverage(shapes, at: P(x: x, y: y))
        }
        XCTAssertTrue(covered(FaceGeometry.eyeShapes(face), 0.42, 0.40))
        XCTAssertFalse(covered(FaceGeometry.eyeShapes(face), 0.50, 0.40))

        // Under-eye regions sit below each eye, not on it.
        let underEye = FaceGeometry.underEyeShapes(face)
        XCTAssertEqual(underEye.count, 2)
        XCTAssertTrue(covered(underEye, 0.42, 0.435))
        XCTAssertFalse(covered(underEye, 0.42, 0.395))
        XCTAssertFalse(covered(underEye, 0.50, 0.55))

        // Lips exclude the mouth opening; teeth are exactly that opening.
        XCTAssertTrue(covered(FaceGeometry.lipShapes(face), 0.5, 0.595))
        XCTAssertFalse(covered(FaceGeometry.lipShapes(face), 0.5, 0.58))
        XCTAssertTrue(covered(FaceGeometry.teethShapes(face), 0.5, 0.58))

        // The head region grows with reach and always contains the face.
        let near = FaceGeometry.headShape(face, reach: 0.1), far = FaceGeometry.headShape(face, reach: 1)
        XCTAssertTrue(near.contains(P(x: 0.5, y: 0.45)))
        XCTAssertFalse(near.contains(P(x: 0.5, y: 1.2)))
        XCTAssertTrue(far.contains(P(x: 0.5, y: 1.2)))
        XCTAssertEqual(FaceGeometry.chinY(face), 0.7, accuracy: 1e-9)
    }

    func testIncompleteLandmarksProduceNoShapesRatherThanCrashing() {
        var face = sampleFace()
        face.contour = []
        face.leftEye = []
        face.outerLips = []
        XCTAssertTrue(FaceGeometry.skinShapes(face).isEmpty)
        XCTAssertEqual(FaceGeometry.eyeShapes(face).count, 1)
        XCTAssertTrue(FaceGeometry.lipShapes(face).isEmpty)
    }
}
