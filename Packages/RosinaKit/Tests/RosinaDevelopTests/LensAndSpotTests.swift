import XCTest
@testable import RosinaDevelop

final class LensTests: XCTestCase {
    func testDistortionDirectionAndFill() {
        XCTAssertEqual(LensMath.distortionCoefficient(0), 0)
        let barrelFix = LensMath.distortionCoefficient(100)
        XCTAssertLessThan(barrelFix, 0)
        XCTAssertGreaterThan(LensMath.distortionCoefficient(-100), 0)
        XCTAssertEqual(LensMath.distortionCoefficient(500), barrelFix)            // clamped
        // Removing barrel distortion samples corners from nearer the centre (stretching them out)...
        let corner = LensMath.sourcePoint(x: 0.7, y: 0.7, k: barrelFix)
        XCTAssertLessThan(abs(corner.x), 0.7)
        // ...and leaves the centre where it is.
        XCTAssertEqual(LensMath.sourcePoint(x: 0, y: 0, k: barrelFix).x, 0)
        // Pincushion removal samples corners from outside the frame, so the result is enlarged to fill.
        let k = LensMath.distortionCoefficient(-100)
        let scale = LensMath.fillScale(k: k)
        XCTAssertLessThan(scale, 1)
        let farthest = LensMath.sourcePoint(x: 0.7071 * scale, y: 0.7071 * scale, k: k)
        XCTAssertLessThanOrEqual(hypot(farthest.x, farthest.y), 1.0001)
        XCTAssertEqual(LensMath.fillScale(k: barrelFix), 1)

        XCTAssertEqual(LensMath.fringeScale(0), 1)
        XCTAssertGreaterThan(LensMath.fringeScale(50), 1)
        XCTAssertLessThan(LensMath.fringeScale(-50), 1)
        var settings = EditSettings()
        XCTAssertTrue(LensMath.isIdentity(settings))
        settings[.fringeBlueYellow] = 10
        XCTAssertFalse(LensMath.isIdentity(settings))
        XCTAssertEqual(SettingsGroup.group(of: .lensDistortion), .lensCorrections)
    }
}

final class SpotTests: XCTestCase {
    func testSourceStaysInsideAndOffTheSpot() {
        for (x, y) in [(0.5, 0.5), (0.98, 0.5), (0.02, 0.02), (0.5, 0.97), (0.95, 0.95)] {
            for aspect in [1.5, 0.66, 1.0] {
                let spot = Spot.at(x: x, y: y, radius: 0.02, aspect: aspect)
                let rx = aspect >= 1 ? spot.radius : spot.radius * aspect
                let ry = aspect >= 1 ? spot.radius * aspect : spot.radius
                XCTAssertGreaterThanOrEqual(spot.sourceX - rx, -1e-9, "\(x),\(y),\(aspect)")
                XCTAssertLessThanOrEqual(spot.sourceX + rx, 1 + 1e-9)
                XCTAssertGreaterThanOrEqual(spot.sourceY - ry, -1e-9)
                XCTAssertLessThanOrEqual(spot.sourceY + ry, 1 + 1e-9)
                // Not overlapping the spot itself.
                let dx = (spot.sourceX - x) / rx, dy = (spot.sourceY - y) / ry
                XCTAssertGreaterThanOrEqual(hypot(dx, dy), 2 - 1e-9)
            }
        }
        let first = Spot.at(x: 0.5, y: 0.5, radius: 0.02, aspect: 1.5)
        XCTAssertGreaterThan(first.sourceX, 0.5)                       // prefers the right
        XCTAssertEqual(first.sourceY, 0.5)
        XCTAssertEqual(Spot.at(x: 0.5, y: 0.5, radius: 9, aspect: 1).radius, 0.25)   // clamped
    }

    func testCodingAndOldDocuments() throws {
        var settings = EditSettings()
        settings.spots = [Spot.at(x: 0.3, y: 0.3, radius: 0.01, aspect: 1.5, mode: .clone)]
        var brush = Mask(kind: .brush)
        brush.strokes = [BrushStroke(points: [CurvePoint(x: 0.2, y: 0.2), CurvePoint(x: 0.4, y: 0.2)], radius: 0.02)]
        brush.eraseStrokes = [BrushStroke(points: [CurvePoint(x: 0.3, y: 0.2)], radius: 0.01)]
        settings.masks = [brush]
        let decoded = try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)

        // A mask saved before brush masks existed still loads.
        let old = #"{"masks":[{"id":"6F1E8C1A-0000-4000-8000-000000000001","name":"Sky","kind":"linearGradient","isEnabled":true,"isInverted":false,"parameters":{},"adjustments":{"exposure":-0.5}}]}"#
        let loaded = try JSONDecoder().decode(EditSettings.self, from: Data(old.utf8))
        XCTAssertEqual(loaded.masks.first?.name, "Sky")
        XCTAssertTrue(loaded.masks.first?.strokes.isEmpty ?? false)
        XCTAssertTrue(loaded.spots.isEmpty)
    }

    func testBrushMaskCoverageWithErasing() {
        var brush = Mask(kind: .brush)
        brush.strokes = [BrushStroke(points: [CurvePoint(x: 0.2, y: 0.5), CurvePoint(x: 0.8, y: 0.5)], radius: 0.05)]
        brush.eraseStrokes = [BrushStroke(points: [CurvePoint(x: 0.5, y: 0.5)], radius: 0.05)]
        let shapes = brush.brushShapes
        func covered(_ x: Double, _ y: Double) -> Bool { FaceGeometry.coverage(shapes, at: MaskMath.Point(x: x, y: y)) }
        XCTAssertTrue(covered(0.3, 0.5))
        XCTAssertFalse(covered(0.5, 0.5))           // erased
        XCTAssertTrue(covered(0.7, 0.52))
        XCTAssertFalse(covered(0.3, 0.7))           // never painted
        XCTAssertEqual(MaskKind.brush.parameters.map(\.key), ["feather"])
    }

    func testSyncingSpotsGivesNewIdentities() {
        var source = EditSettings()
        source.spots = [Spot.at(x: 0.5, y: 0.5, radius: 0.01, aspect: 1)]
        source[.lensDistortion] = 20
        let notChosen = EditSettings().applying(SettingsGroup.defaultSelection, from: source)
        XCTAssertTrue(notChosen.spots.isEmpty)                      // spot removal is off by default
        XCTAssertEqual(notChosen[.lensDistortion], 20)              // lens corrections are on by default
        let chosen = EditSettings().applying([.spotRemoval], from: source)
        XCTAssertEqual(chosen.spots.count, 1)
        XCTAssertNotEqual(chosen.spots[0].id, source.spots[0].id)
        XCTAssertEqual(chosen.spots[0].x, 0.5)
    }
}
