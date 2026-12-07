import XCTest
@testable import RosinaDevelop

private func settings(_ configure: (inout EditSettings) -> Void) -> EditSettings {
    var s = EditSettings()
    configure(&s)
    return s
}

private func assertClose(_ a: RGB, _ b: RGB, accuracy: Float = 0.002, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.r, b.r, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(a.g, b.g, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(a.b, b.b, accuracy: accuracy, file: file, line: line)
}

private let samples: [RGB] = [
    RGB(0, 0, 0), RGB(1, 1, 1), RGB(0.5, 0.5, 0.5), RGB(0.18, 0.18, 0.18), RGB(0.8, 0.2, 0.1),
    RGB(0.1, 0.7, 0.3), RGB(0.2, 0.3, 0.9), RGB(0.9, 0.8, 0.2), RGB(0.6, 0.4, 0.35), RGB(0.05, 0.02, 0.1), RGB(0.8, 0.2, 0.7), RGB(0.2, 0.7, 0.75),
]

final class EditSettingsTests: XCTestCase {
    func testDefaultsAndSparseStorage() {
        var s = EditSettings()
        XCTAssertTrue(s.isDefault)
        XCTAssertEqual(s[.exposure], 0)
        XCTAssertEqual(s[.sharpenRadius], 1)
        XCTAssertEqual(s[.vignetteMidpoint], 50)
        XCTAssertEqual(s[.mixer(output: .red, input: .red)], 100)
        XCTAssertEqual(s[.mixer(output: .red, input: .green)], 0)
        s[.exposure] = 1.25
        XCTAssertEqual(s.values, ["exposure": 1.25])
        s[.exposure] = 0            // back to default removes the entry
        XCTAssertTrue(s.isDefault)
    }

    func testEveryAdjustmentHasAUniqueIDAndDefaultInRange() {
        XCTAssertEqual(Set(Adjustments.all.map(\.id)).count, Adjustments.all.count)
        for descriptor in Adjustments.all {
            XCTAssertTrue(descriptor.range.contains(descriptor.defaultValue), descriptor.id.rawValue)
        }
        XCTAssertEqual(Adjustments.hsl(.hue).count, 8)
    }

    func testCodableRoundTripAndForwardCompatibility() throws {
        var s = EditSettings()
        s[.contrast] = 30
        s[.hsl(.orange, .saturation)] = -20
        s.curves.master = [CurvePoint(x: 0.25, y: 0.2), CurvePoint(x: 0.75, y: 0.8)]
        s.crop = CropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        s.quarterTurns = 1
        s.profile = .vivid
        var mask = Mask(kind: .radialGradient)
        mask.adjustments["exposure"] = 0.5
        s.masks = [mask]
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(EditSettings.self, from: data), s)

        // A document from an older version with only some keys still loads.
        let old = Data(#"{"values":{"exposure":0.5}}"#.utf8)
        let decoded = try JSONDecoder().decode(EditSettings.self, from: old)
        XCTAssertEqual(decoded[.exposure], 0.5)
        XCTAssertEqual(decoded.crop, .full)
        XCTAssertTrue(decoded.masks.isEmpty)
    }
}

final class ColorTransformTests: XCTestCase {
    func testDefaultSettingsAreIdentity() {
        let transform = ColorTransform(EditSettings())
        XCTAssertTrue(transform.isIdentity)
        for sample in samples { assertClose(transform.apply(sample), sample) }
    }

    func testEveryNonGeometricAdjustmentChangesTheImageAndStaysInRange() {
        let spatial: Set<AdjustmentID> = [.exposure, .temperature, .tint, .sharpening, .sharpenRadius, .noiseReduction,
                                          .texture, .clarity, .grain, .vignette, .vignetteMidpoint, .straighten,
                                          .perspectiveVertical, .perspectiveHorizontal, .gradingBalance,
                                          .lensDistortion, .lensVignetting, .lensVignettingMidpoint,
                                          .fringeRedCyan, .fringeBlueYellow]
        for descriptor in Adjustments.all where !spatial.contains(descriptor.id) {
            if descriptor.id.rawValue.hasSuffix(".hue") && descriptor.id.rawValue.hasPrefix("grading") { continue }
            for extreme in [descriptor.range.lowerBound, descriptor.range.upperBound] where extreme != descriptor.defaultValue {
                let transform = ColorTransform(settings { $0[descriptor.id] = extreme })
                XCTAssertFalse(transform.isIdentity, descriptor.id.rawValue)
                var changed = false
                for sample in samples {
                    let out = transform.apply(sample)
                    for v in [out.r, out.g, out.b] {
                        XCTAssertTrue(v >= 0 && v <= 1 && !v.isNaN, "\(descriptor.id.rawValue) out of range")
                    }
                    if abs(out.r - sample.r) + abs(out.g - sample.g) + abs(out.b - sample.b) > 0.005 { changed = true }
                }
                XCTAssertTrue(changed, "\(descriptor.id.rawValue) at \(extreme) had no effect")
            }
        }
    }

    func testToneSlidersMoveTheExpectedRegionAndStayMonotonic() {
        let ids: [AdjustmentID] = [.contrast, .highlights, .shadows, .whites, .blacks]
        for id in ids {
            for amount in [-100.0, 100.0] {
                let transform = ColorTransform(settings { $0[id] = amount })
                var previous: Float = -1
                for step in 0...100 {
                    let y = transform.toneResponse(Float(step) / 100)
                    XCTAssertGreaterThanOrEqual(y, previous - 1e-5, "\(id.rawValue) \(amount) not monotonic at \(step)")
                    previous = y
                }
            }
        }
        let grey = { (v: Float) in RGB(v, v, v) }
        // Shadows lift dark tones far more than bright ones; highlights the reverse.
        let shadows = ColorTransform(settings { $0[.shadows] = 100 })
        XCTAssertGreaterThan(shadows.apply(grey(0.3)).r - 0.3, 0.08)
        XCTAssertLessThan(shadows.apply(grey(0.9)).r - 0.9, 0.02)
        let highlights = ColorTransform(settings { $0[.highlights] = -100 })
        XCTAssertLessThan(highlights.apply(grey(0.7)).r - 0.7, -0.08)
        XCTAssertGreaterThan(highlights.apply(grey(0.1)).r - 0.1, -0.02)
        // Contrast pivots around mid-grey.
        let contrast = ColorTransform(settings { $0[.contrast] = 100 })
        XCTAssertEqual(contrast.apply(grey(0.5)).r, 0.5, accuracy: 0.002)
        XCTAssertLessThan(contrast.apply(grey(0.25)).r, 0.25)
        XCTAssertGreaterThan(contrast.apply(grey(0.75)).r, 0.75)
        // Blacks and whites move the ends.
        XCTAssertGreaterThan(ColorTransform(settings { $0[.blacks] = 100 }).apply(grey(0)).r, 0.15)
        XCTAssertLessThan(ColorTransform(settings { $0[.whites] = -100 }).apply(grey(1)).r, 0.85)
    }

    func testSaturationAndVibrance() {
        let red = RGB(0.8, 0.2, 0.1)
        let grey = ColorTransform(settings { $0[.saturation] = -100 }).apply(red)
        XCTAssertEqual(grey.r, grey.g, accuracy: 0.002)
        XCTAssertEqual(grey.g, grey.b, accuracy: 0.002)
        XCTAssertEqual(grey.r, red.luma, accuracy: 0.002)       // luminance preserved
        assertClose(ColorTransform(settings { $0.profile = .monochrome }).apply(red), grey)

        // Vibrance boosts a muted colour proportionally more than a vivid one.
        func spread(_ c: RGB) -> Float { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }
        let vibrance = ColorTransform(settings { $0[.vibrance] = 100 })
        let muted = RGB(0.55, 0.5, 0.45), vivid = RGB(0.9, 0.3, 0.1)
        let mutedGain = spread(vibrance.apply(muted)) / spread(muted)
        let vividGain = spread(vibrance.apply(vivid)) / spread(vivid)
        XCTAssertGreaterThan(mutedGain, vividGain)
        XCTAssertGreaterThan(mutedGain, 1.5)
        // Neutral greys never gain colour.
        assertClose(vibrance.apply(RGB(0.4, 0.4, 0.4)), RGB(0.4, 0.4, 0.4))
    }

    func testHSLOnlyAffectsTheTargetedHue() {
        let desaturateBlue = ColorTransform(settings { $0[.hsl(.blue, .saturation)] = -100 })
        let blue = RGB(0.1, 0.1, 0.9), red = RGB(0.9, 0.1, 0.1), green = RGB(0.1, 0.9, 0.1)
        let out = desaturateBlue.apply(blue)
        XCTAssertEqual(out.r, out.b, accuracy: 0.01)            // blue became grey
        assertClose(desaturateBlue.apply(red), red)
        assertClose(desaturateBlue.apply(green), green)
        assertClose(desaturateBlue.apply(RGB(0.5, 0.5, 0.5)), RGB(0.5, 0.5, 0.5))

        // Shifting red's hue positively moves it towards orange (more green).
        let shifted = ColorTransform(settings { $0[.hsl(.red, .hue)] = 100 }).apply(red)
        XCTAssertGreaterThan(shifted.g, red.g + 0.2)
        // Luminance darkens the targeted colour.
        XCTAssertLessThan(ColorTransform(settings { $0[.hsl(.green, .luminance)] = -100 }).apply(green).luma, green.luma)
    }

    func testCurvesChannelMixerGradingAndCalibration() {
        let mid = RGB(0.5, 0.5, 0.5)
        let lifted = ColorTransform(settings { $0.curves.master = [CurvePoint(x: 0.5, y: 0.7)] }).apply(mid)
        assertClose(lifted, RGB(0.7, 0.7, 0.7), accuracy: 0.005)
        let redOnly = ColorTransform(settings { $0.curves.red = [CurvePoint(x: 0.5, y: 0.3)] }).apply(mid)
        XCTAssertEqual(redOnly.r, 0.3, accuracy: 0.005)
        XCTAssertEqual(redOnly.g, 0.5, accuracy: 0.002)

        // Mixer: red output taken entirely from the green channel.
        let mixer = ColorTransform(settings {
            $0[.mixer(output: .red, input: .red)] = 0
            $0[.mixer(output: .red, input: .green)] = 100
        })
        assertClose(mixer.apply(RGB(0.2, 0.6, 0.4)), RGB(0.6, 0.6, 0.4))

        // Grading: a blue tint in the shadows changes dark tones, not bright ones.
        let grading = ColorTransform(settings {
            $0[.gradingHue(.shadows)] = 240
            $0[.gradingSaturation(.shadows)] = 100
        })
        let dark = grading.apply(RGB(0.15, 0.15, 0.15))
        XCTAssertGreaterThan(dark.b, dark.r + 0.1)
        assertClose(grading.apply(RGB(1, 1, 1)), RGB(1, 1, 1))

        let calibration = ColorTransform(settings { $0[.calibrationSaturation(.green)] = -100 })
        let green = RGB(0.1, 0.9, 0.1)
        let calibrated = calibration.apply(green)
        XCTAssertLessThan(calibrated.g - calibrated.r, green.g - green.r)
    }

    func testCubeLayoutMatchesCoreImageExpectation() {
        let size = 5
        let identity = ColorTransform(EditSettings()).cube(size: size)
        XCTAssertEqual(identity.count, size * size * size * 4)
        // Entry (r=4, g=0, b=0) is index 4: red varies fastest.
        XCTAssertEqual(Array(identity[16..<20]), [1, 0, 0, 1])
        // Entry (r=0, g=1, b=0) is index `size`.
        XCTAssertEqual(Array(identity[(size * 4)..<(size * 4 + 4)]), [0, 0.25, 0, 1])
        // Entry (r=0, g=0, b=1) is index `size * size`.
        XCTAssertEqual(Array(identity[(size * size * 4)..<(size * size * 4 + 4)]), [0, 0, 0.25, 1])
        let inverted = ColorTransform(settings { $0.curves.master = [CurvePoint(x: 0, y: 1), CurvePoint(x: 1, y: 0)] })
        let cube = inverted.cube(size: 2)
        XCTAssertEqual(Array(cube[0..<4]), [1, 1, 1, 1])
        XCTAssertEqual(Array(cube[28..<32]), [0, 0, 0, 1])
    }

    func testExposureAndWhiteBalanceGains() {
        let neutral = ExposureWhiteBalance.gains(exposure: 0, temperature: 0, tint: 0)
        XCTAssertEqual(neutral.r, 1, accuracy: 1e-9)
        XCTAssertEqual(neutral.g, 1, accuracy: 1e-9)
        XCTAssertEqual(neutral.b, 1, accuracy: 1e-9)
        let plusOne = ExposureWhiteBalance.gains(exposure: 1, temperature: 0, tint: 0)
        XCTAssertEqual(plusOne.r, 2, accuracy: 1e-9)
        let warm = ExposureWhiteBalance.gains(exposure: 0, temperature: 100, tint: 0)
        XCTAssertGreaterThan(warm.r, 1)
        XCTAssertLessThan(warm.b, 1)
        XCTAssertEqual(0.2126 * warm.r + 0.7152 * warm.g + 0.0722 * warm.b, 1, accuracy: 1e-9)
        let magenta = ExposureWhiteBalance.gains(exposure: 0, temperature: 0, tint: 100)
        XCTAssertLessThan(magenta.g, 1)
        XCTAssertGreaterThan(magenta.r, 1)
    }
}

final class ToneCurveTests: XCTestCase {
    func testIdentityAndInterpolation() {
        XCTAssertTrue(ToneCurve(points: []).isIdentity)
        XCTAssertTrue(ToneCurve(points: [CurvePoint(x: 0.5, y: 0.5)]).isIdentity)
        let curve = ToneCurve(points: [CurvePoint(x: 0.25, y: 0.15), CurvePoint(x: 0.75, y: 0.85)])
        XCTAssertFalse(curve.isIdentity)
        XCTAssertEqual(curve.evaluate(0), 0, accuracy: 0.001)
        XCTAssertEqual(curve.evaluate(1), 1, accuracy: 0.001)
        XCTAssertEqual(curve.evaluate(0.25), 0.15, accuracy: 0.005)
        XCTAssertEqual(curve.evaluate(0.75), 0.85, accuracy: 0.005)
    }

    func testMonotonePointsGiveAMonotoneCurveWithoutOvershoot() {
        let curve = ToneCurve(points: [CurvePoint(x: 0.1, y: 0.02), CurvePoint(x: 0.2, y: 0.6),
                                       CurvePoint(x: 0.9, y: 0.65), CurvePoint(x: 0.3, y: 0.62)])
        for index in 1..<ToneCurve.tableSize {
            XCTAssertGreaterThanOrEqual(curve.table[index], curve.table[index - 1] - 1e-6)
        }
        XCTAssertTrue(curve.table.allSatisfy { $0 >= 0 && $0 <= 1 })
    }
}

final class GeometryAndMaskTests: XCTestCase {
    func testInscribedScale() {
        XCTAssertEqual(Geometry.inscribedScale(width: 6000, height: 4000, degrees: 0), 1, accuracy: 1e-9)
        let scale = Geometry.inscribedScale(width: 6000, height: 4000, degrees: 5)
        XCTAssertLessThan(scale, 1)
        XCTAssertEqual(scale, Geometry.inscribedScale(width: 6000, height: 4000, degrees: -5), accuracy: 1e-9)
        // The four corners of the inscribed rectangle lie inside the rotated image.
        let radians = 5.0 * .pi / 180
        for (sx, sy) in [(1.0, 1.0), (1, -1), (-1, 1), (-1, -1)] {
            let x = sx * 3000 * scale, y = sy * 2000 * scale
            let u = x * cos(radians) + y * sin(radians), v = -x * sin(radians) + y * cos(radians)
            XCTAssertLessThanOrEqual(abs(u), 3000 + 1e-6)
            XCTAssertLessThanOrEqual(abs(v), 2000 + 1e-6)
        }
        XCTAssertEqual(Geometry.inscribedScale(width: 1000, height: 1000, degrees: 45), 1 / 2.0.squareRoot(), accuracy: 1e-9)
    }

    func testAspectRatiosAndCentredCrop() {
        XCTAssertNil(Geometry.aspectRatio("free", originalWidth: 6000, originalHeight: 4000))
        XCTAssertEqual(Geometry.aspectRatio("original", originalWidth: 6000, originalHeight: 4000), 1.5)
        XCTAssertEqual(Geometry.aspectRatio("4:5", originalWidth: 1, originalHeight: 1), 0.8)
        XCTAssertEqual(Geometry.aspectRatio("16:9", originalWidth: 1, originalHeight: 1)!, 16.0 / 9, accuracy: 1e-9)
        let square = Geometry.centredCrop(aspect: 1, imageWidth: 6000, imageHeight: 4000)
        XCTAssertEqual(square.width * 6000, square.height * 4000, accuracy: 1e-6)
        XCTAssertEqual(square.height, 1)
        XCTAssertEqual(square.x, (1 - square.width) / 2, accuracy: 1e-9)
        let wide = Geometry.centredCrop(aspect: 16.0 / 9, imageWidth: 6000, imageHeight: 4000)
        XCTAssertEqual(wide.width, 1)
        XCTAssertEqual((wide.width * 6000) / (wide.height * 4000), 16.0 / 9, accuracy: 1e-6)
        XCTAssertEqual(CropRect(x: 0.9, y: -1, width: 0.5, height: 3).clamped, CropRect(x: 0.5, y: 0, width: 0.5, height: 1))
    }

    func testPerspective() {
        XCTAssertEqual(Geometry.perspectiveQuad(vertical: 0, horizontal: 0),
                       Geometry.Quad(topLeft: .init(x: 0, y: 0), topRight: .init(x: 1, y: 0),
                                     bottomRight: .init(x: 1, y: 1), bottomLeft: .init(x: 0, y: 1)))
        let quad = Geometry.perspectiveQuad(vertical: 100, horizontal: 0)
        XCTAssertEqual(quad.topLeft.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(quad.topRight.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(quad.bottomLeft.x, 0)
        let inner = Geometry.perspectiveInnerRect(vertical: 100, horizontal: -50)
        XCTAssertEqual(inner.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(inner.y, 0.1, accuracy: 1e-9)
        XCTAssertEqual(inner.width, 0.6, accuracy: 1e-9)
    }

    func testGradientMasks() {
        var linear = Mask(kind: .linearGradient)
        linear.parameters = ["centerX": 0.5, "centerY": 0.5, "angle": 0, "feather": 0.2]
        let points = MaskMath.linearGradientPoints(mask: linear, width: 1000, height: 500)
        XCTAssertEqual(points.full.x, 500, accuracy: 1e-6)
        XCTAssertEqual(points.full.y, 150, accuracy: 1e-6)      // above centre: mask covers the top
        XCTAssertEqual(points.none.y, 350, accuracy: 1e-6)
        linear.parameters["angle"] = 90
        let rotated = MaskMath.linearGradientPoints(mask: linear, width: 1000, height: 500)
        XCTAssertEqual(rotated.full.y, 250, accuracy: 1e-6)
        XCTAssertEqual(abs(rotated.full.x - rotated.none.x), 200, accuracy: 1e-6)

        var radial = Mask(kind: .radialGradient)
        radial.parameters = ["radius": 0.5, "feather": 0.5]
        let circle = MaskMath.radialGradient(mask: radial, width: 1000, height: 500)
        XCTAssertEqual(circle.outerRadius, 250, accuracy: 1e-6)
        XCTAssertEqual(circle.innerRadius, 125, accuracy: 1e-6)
        XCTAssertEqual(circle.centre, MaskMath.Point(x: 500, y: 250))
    }

    func testRangeMasks() {
        var luminance = Mask(kind: .luminanceRange)
        luminance.parameters = ["low": 0.6, "high": 1, "smoothness": 0.1]
        XCTAssertEqual(MaskMath.luminanceWeight(mask: luminance, color: RGB(0.9, 0.9, 0.9)), 1)
        XCTAssertEqual(MaskMath.luminanceWeight(mask: luminance, color: RGB(1, 1, 1)), 1)
        XCTAssertEqual(MaskMath.luminanceWeight(mask: luminance, color: RGB(0.3, 0.3, 0.3)), 0)
        let partial = MaskMath.luminanceWeight(mask: luminance, color: RGB(0.55, 0.55, 0.55))
        XCTAssertTrue(partial > 0 && partial < 1)

        let sky = Mask(kind: .colorRange)   // defaults target blue
        XCTAssertEqual(MaskMath.colorWeight(mask: sky, color: RGB(0.3, 0.5, 0.9)), 1)
        XCTAssertEqual(MaskMath.colorWeight(mask: sky, color: RGB(0.9, 0.3, 0.2)), 0)
        XCTAssertEqual(MaskMath.colorWeight(mask: sky, color: RGB(0.5, 0.5, 0.5)), 0)   // greys excluded
        XCTAssertEqual(MaskMath.weightCube(mask: sky, size: 4)?.count, 4 * 4 * 4 * 4)
        XCTAssertNil(MaskMath.weightCube(mask: Mask(kind: .subject)))
    }
}

final class EditHistoryTests: XCTestCase {
    func testRecordUndoRedoAndJump() {
        var history = EditHistory()
        XCTAssertFalse(history.canUndo)
        let a = settings { $0[.exposure] = 0.5 }
        let b = settings { $0[.exposure] = 0.5; $0[.contrast] = 20 }
        let c = settings { $0[.exposure] = 0.5; $0[.contrast] = 20; $0[.vibrance] = 10 }
        XCTAssertTrue(history.record("Exposure", a))
        XCTAssertFalse(history.record("Exposure", a))           // unchanged: not recorded
        history.record("Contrast", b)
        history.record("Vibrance", c)
        XCTAssertEqual(history.steps.map(\.label), ["Original", "Exposure", "Contrast", "Vibrance"])

        XCTAssertEqual(history.undo(), b)
        XCTAssertEqual(history.undo(), a)
        XCTAssertEqual(history.redo(), b)
        XCTAssertEqual(history.jump(to: 0), EditSettings())     // back to the original
        XCTAssertEqual(history.jump(to: 3), c)                  // nothing was lost
        XCTAssertNil(history.jump(to: 9))

        // A new edit after going back discards the undone steps.
        history.jump(to: 1)
        history.record("Shadows", settings { $0[.shadows] = 40 })
        XCTAssertEqual(history.steps.map(\.label), ["Original", "Exposure", "Shadows"])
        XCTAssertFalse(history.canRedo)
    }

    func testHistoryIsCappedButKeepsOriginalAndSurvivesCoding() throws {
        var history = EditHistory()
        for index in 1...(EditHistory.maximumSteps + 50) {
            history.record("Step \(index)", settings { $0[.exposure] = Double(index) / 1000 })
        }
        XCTAssertEqual(history.steps.count, EditHistory.maximumSteps)
        XCTAssertEqual(history.steps.first?.label, "Original")
        XCTAssertEqual(history.steps.last?.label, "Step \(EditHistory.maximumSteps + 50)")
        XCTAssertEqual(history.currentIndex, history.steps.count - 1)
        let decoded = try JSONDecoder().decode(EditHistory.self, from: JSONEncoder().encode(history))
        XCTAssertEqual(decoded, history)
    }
}
