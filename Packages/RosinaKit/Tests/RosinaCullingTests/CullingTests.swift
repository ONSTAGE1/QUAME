import XCTest
@testable import RosinaCulling

// MARK: Synthetic images

private struct Generator {
    var state: UInt64
    mutating func next() -> UInt8 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return UInt8(truncatingIfNeeded: state >> 33)
    }
}

/// Fine random detail of moderate contrast (brightness 108...148): a stand-in
/// for a crisply focused photograph. Full-range noise would be far more
/// contrasty than any real image.
private func noise(width: Int = 256, height: Int = 192, seed: UInt64 = 7) -> LumaImage {
    var generator = Generator(state: seed)
    return LumaImage(width: width, height: height,
                     pixels: (0..<(width * height)).map { _ in 108 + generator.next() % 41 })
}

/// Box blur. `dx`/`dy` are the half-widths; a one-directional blur imitates motion.
private func blurred(_ image: LumaImage, dx: Int, dy: Int) -> LumaImage {
    var output = [UInt8](repeating: 0, count: image.pixels.count)
    for y in 0..<image.height {
        for x in 0..<image.width {
            var total = 0, count = 0
            for oy in -dy...dy {
                for ox in -dx...dx {
                    let sx = min(max(x + ox, 0), image.width - 1), sy = min(max(y + oy, 0), image.height - 1)
                    total += Int(image.pixels[sy * image.width + sx])
                    count += 1
                }
            }
            output[y * image.width + x] = UInt8(total / count)
        }
    }
    return LumaImage(width: image.width, height: image.height, pixels: output)
}

private func flat(_ value: UInt8, width: Int = 64, height: Int = 48) -> LumaImage {
    LumaImage(width: width, height: height, pixels: [UInt8](repeating: value, count: width * height))
}

private func analysis(sharpness: Double = 0.8, motionBlur: Double = 0, mean: Double = 0.45, highlights: Double = 0,
                      shadows: Double = 0, hash: UInt64 = 0, faces: [FaceMetrics] = []) -> ImageAnalysis {
    ImageAnalysis(sharpness: sharpness, motionBlur: motionBlur, meanLuminance: mean, clippedHighlights: highlights,
                  clippedShadows: shadows, hash: hash, faces: faces)
}

private func face(eyes: Double? = 1, quality: Double? = 0.8, sharpness: Double = 0.8,
                  bounds: NormalizedRect = NormalizedRect(x: 0.4, y: 0.25, width: 0.2, height: 0.25)) -> FaceMetrics {
    FaceMetrics(bounds: bounds, eyesOpen: eyes, captureQuality: quality, yaw: 0, roll: 0, sharpness: sharpness,
                meanLuminance: 0.55)
}

private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

final class PixelAnalysisTests: XCTestCase {
    func testSharpnessFallsAsAnImageIsBlurred() {
        let sharp = noise()
        let slightlySoft = blurred(sharp, dx: 1, dy: 1)
        let verySoft = blurred(sharp, dx: 4, dy: 4)
        let a = PixelAnalysis.sharpness(sharp), b = PixelAnalysis.sharpness(slightlySoft), c = PixelAnalysis.sharpness(verySoft)
        XCTAssertGreaterThan(a, b)
        XCTAssertGreaterThan(b, c)
        XCTAssertGreaterThan(a, 0.9)
        XCTAssertLessThan(c, 0.3)
        XCTAssertEqual(PixelAnalysis.sharpness(flat(128)), 0)
    }

    func testSharpSubjectOnSoftBackgroundStillCountsAsSharp() {
        // Shallow depth of field: everything blurred except one region.
        let detail = noise()
        let soft = blurred(detail, dx: 5, dy: 5)
        var pixels = soft.pixels
        for y in 60..<130 {
            for x in 90..<170 { pixels[y * detail.width + x] = detail.pixels[y * detail.width + x] }
        }
        let portrait = LumaImage(width: detail.width, height: detail.height, pixels: pixels)
        XCTAssertGreaterThan(PixelAnalysis.sharpness(portrait), 0.85)
        XCTAssertLessThan(PixelAnalysis.sharpness(soft), 0.3)
        // Region sharpness tells the subject from the background.
        let subject = NormalizedRect(x: 0.4, y: 0.35, width: 0.2, height: 0.25)
        let corner = NormalizedRect(x: 0, y: 0, width: 0.2, height: 0.2)
        XCTAssertGreaterThan(PixelAnalysis.sharpness(portrait, in: subject), PixelAnalysis.sharpness(portrait, in: corner) + 0.4)
    }

    func testMotionBlurIsDistinguishedFromDefocus() {
        let sharp = noise()
        let motion = blurred(sharp, dx: 6, dy: 0)       // horizontal streaks
        let defocus = blurred(sharp, dx: 3, dy: 3)      // soft in every direction
        XCTAssertLessThan(PixelAnalysis.gradientCoherence(sharp), 0.1)
        XCTAssertLessThan(PixelAnalysis.gradientCoherence(defocus), 0.15)
        XCTAssertGreaterThan(PixelAnalysis.gradientCoherence(motion), 0.6)

        func likelihood(_ image: LumaImage) -> Double {
            PixelAnalysis.motionBlur(sharpness: PixelAnalysis.sharpness(image),
                                     coherence: PixelAnalysis.gradientCoherence(image))
        }
        XCTAssertGreaterThan(likelihood(motion), 0.5)
        XCTAssertLessThan(likelihood(defocus), 0.25)
        XCTAssertLessThan(likelihood(sharp), 0.05)
    }

    func testExposureStatistics() {
        var pixels = [UInt8](repeating: 128, count: 100)
        for index in 0..<10 { pixels[index] = 255 }
        for index in 10..<30 { pixels[index] = 0 }
        let stats = PixelAnalysis.exposure(LumaImage(width: 10, height: 10, pixels: pixels))
        XCTAssertEqual(stats.clippedHighlights, 0.1, accuracy: 1e-9)
        XCTAssertEqual(stats.clippedShadows, 0.2, accuracy: 1e-9)
        let expectedMean: Double = Double(10 * 255 + 70 * 128) / 100.0 / 255.0
        XCTAssertEqual(stats.mean, expectedMean, accuracy: 1e-9)
        XCTAssertEqual(PixelAnalysis.meanLuminance(flat(51), in: NormalizedRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)),
                       0.2, accuracy: 1e-9)
    }

    func testDifferenceHashGroupsLookAlikesAndSeparatesDifferentScenes() {
        // Smooth large-scale structure, as in a real photograph.
        func scene(_ seed: UInt64) -> LumaImage { blurred(noise(width: 180, height: 120, seed: seed), dx: 12, dy: 12) }
        let a = scene(1)
        let brighter = LumaImage(width: a.width, height: a.height, pixels: a.pixels.map { UInt8(min(Int($0) + 12, 255)) })
        let other = scene(99)
        let hashA = PixelAnalysis.differenceHash(a)
        XCTAssertEqual(hashA, PixelAnalysis.differenceHash(a))
        XCTAssertLessThanOrEqual(PixelAnalysis.hammingDistance(hashA, PixelAnalysis.differenceHash(brighter)), 2)
        XCTAssertGreaterThan(PixelAnalysis.hammingDistance(hashA, PixelAnalysis.differenceHash(other)), 14)
        XCTAssertEqual(PixelAnalysis.hammingDistance(0b1011, 0b0010), 2)
    }

    func testEyeOpenness() {
        func eye(width: Double, height: Double, tilt: Double = 0) -> [(x: Double, y: Double)] {
            (0..<8).map { index in
                let angle = Double(index) / 8 * 2 * .pi
                let x = cos(angle) * width / 2, y = sin(angle) * height / 2
                return (x * cos(tilt) - y * sin(tilt), x * sin(tilt) + y * cos(tilt))
            }
        }
        let open = EyeGeometry.aspectRatio(eye(width: 30, height: 11))!
        let closed = EyeGeometry.aspectRatio(eye(width: 30, height: 3))!
        XCTAssertEqual(open, 11.0 / 30, accuracy: 0.05)
        XCTAssertEqual(closed, 0.1, accuracy: 0.03)
        // A tilted head gives the same answer.
        XCTAssertEqual(EyeGeometry.aspectRatio(eye(width: 30, height: 11, tilt: 0.6))!, open, accuracy: 0.02)
        XCTAssertEqual(EyeGeometry.openness(aspectRatio: open), 1)
        XCTAssertEqual(EyeGeometry.openness(aspectRatio: closed), 0)
        XCTAssertNil(EyeGeometry.aspectRatio([(0, 0), (1, 1)]))
    }
}

final class ScoringTests: XCTestCase {
    func testWeightsShiftTheScoreAndAreRenormalisedWithoutFaces() {
        let softButWellExposed = analysis(sharpness: 0.3)
        let sharpnessFirst = Scoring.score(softButWellExposed, weights: CullingWeights(sharpness: 1, expression: 0, composition: 0, exposure: 0))
        let exposureFirst = Scoring.score(softButWellExposed, weights: CullingWeights(sharpness: 0, expression: 0, composition: 0, exposure: 1))
        XCTAssertEqual(sharpnessFirst.total, 30, accuracy: 0.01)
        XCTAssertEqual(exposureFirst.total, 100, accuracy: 0.01)

        // No faces: the expression weight is ignored rather than counted as zero.
        let landscape = Scoring.score(analysis(sharpness: 1), weights: CullingWeights(sharpness: 1, expression: 5, composition: 0, exposure: 1))
        XCTAssertNil(landscape.expression)
        XCTAssertEqual(landscape.total, 100, accuracy: 0.01)
        // All weights zero falls back to a plain average instead of dividing by zero.
        let zero = Scoring.score(analysis(), weights: CullingWeights(sharpness: 0, expression: 0, composition: 0, exposure: 0))
        XCTAssertFalse(zero.total.isNaN)
    }

    func testExpressionPrefersOpenEyesAndFaceSharpnessDrivesFocus() {
        let weights = CullingWeights()
        let open = Scoring.score(analysis(faces: [face(eyes: 1)]), weights: weights)
        let blink = Scoring.score(analysis(faces: [face(eyes: 0.05)]), weights: weights)
        XCTAssertGreaterThan(open.total, blink.total)
        XCTAssertFalse(open.flags.contains(.eyesClosed))
        XCTAssertTrue(blink.flags.contains(.eyesClosed))
        // In a group shot one blinking person is enough to flag the frame.
        XCTAssertTrue(Scoring.flags(analysis(faces: [face(eyes: 1), face(eyes: 0.1)])).contains(.eyesClosed))
        // Eyes that could not be located are not reported as closed.
        XCTAssertFalse(Scoring.flags(analysis(faces: [face(eyes: nil)])).contains(.eyesClosed))

        // Sharp background, soft face: judged soft.
        let missedFocus = analysis(sharpness: 0.9, faces: [face(sharpness: 0.1)])
        XCTAssertLessThan(Scoring.sharpnessScore(missedFocus), 0.4)
    }

    func testExposureAndFlags() {
        XCTAssertEqual(Scoring.exposureScore(analysis(mean: 0.45)), 1)
        XCTAssertLessThan(Scoring.exposureScore(analysis(mean: 0.08)), 0.6)
        XCTAssertLessThan(Scoring.exposureScore(analysis(mean: 0.6, highlights: 0.2)), 0.5)
        XCTAssertEqual(Scoring.flags(analysis(sharpness: 0.1)), [.outOfFocus])
        XCTAssertEqual(Scoring.flags(analysis(sharpness: 0.3, motionBlur: 0.8)), [.motionBlur])
        XCTAssertEqual(Scoring.flags(analysis(mean: 0.95)), [.overexposed])
        XCTAssertEqual(Scoring.flags(analysis(mean: 0.02)), [.underexposed])
        XCTAssertTrue(Scoring.flags(analysis()).isEmpty)
    }

    func testComposition() {
        let centred = analysis(faces: [face(bounds: NormalizedRect(x: 0.4, y: 0.2, width: 0.2, height: 0.25))])
        let cutOff = analysis(faces: [face(bounds: NormalizedRect(x: 0, y: 0.7, width: 0.2, height: 0.3))])
        XCTAssertGreaterThan(Scoring.compositionScore(centred), Scoring.compositionScore(cutOff) + 0.3)
        XCTAssertEqual(Scoring.compositionScore(analysis()), 0.6)       // nothing to judge
    }
}

final class CullingEvaluationTests: XCTestCase {
    private func input(_ id: Int64, at seconds: TimeInterval?, _ a: ImageAnalysis) -> CullInput {
        CullInput(id: id, captureDate: seconds.map { t0.addingTimeInterval($0) }, analysis: a)
    }

    func testBurstsSimilarFramesAndSinglesAreGrouped() {
        let result = Culling.evaluate([
            input(1, at: 0, analysis(sharpness: 0.6, hash: 0xFF)),
            input(2, at: 0.3, analysis(sharpness: 0.9, hash: 0xF0F0)),     // burst: time alone links it
            input(3, at: 0.6, analysis(sharpness: 0.7, hash: 0xFF)),
            input(4, at: 20, analysis(sharpness: 0.8, hash: 0xFF)),         // same scene 20 s later: similar
            input(5, at: 40, analysis(sharpness: 0.8, hash: 0xFFFF_FFFF_0000_0000)),   // different scene
            input(6, at: 500, analysis(sharpness: 0.8, hash: 0xFF)),        // look-alike but far apart in time
        ], weights: CullingWeights())

        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(Set(result.groups[0].members), [1, 2, 3, 4])
        XCTAssertFalse(result.groups[0].isBurst)             // frame 4 joined by similarity, not burst timing
        XCTAssertEqual(result.groups[0].best, 2)             // sharpest
        XCTAssertNil(result.group(of: 5))
        XCTAssertNil(result.group(of: 6))
        XCTAssertEqual(result.categories[2], .select)
        XCTAssertEqual(result.categories[1], .duplicate)
        XCTAssertEqual(result.categories[3], .duplicate)
        XCTAssertEqual(result.categories[4], .duplicate)
    }

    func testCategories() {
        let weights = CullingWeights(sharpness: 1, expression: 0, composition: 0, exposure: 0)
        let result = Culling.evaluate([
            input(1, at: 0, analysis(sharpness: 0.9)),                       // strong single
            input(2, at: 100, analysis(sharpness: 0.6)),                     // good single
            input(3, at: 200, analysis(sharpness: 0.4)),                     // needs judgement
            input(4, at: 300, analysis(sharpness: 0.05)),                    // out of focus
            input(5, at: 400, analysis(sharpness: 0.95, faces: [face(eyes: 0, sharpness: 0.95)])),   // sharp but blinking
            input(6, at: 500, analysis(sharpness: 0.9, mean: 0.97)),         // blown out
        ], weights: weights)
        XCTAssertEqual(result.categories[1], .select)
        XCTAssertEqual(result.categories[2], .excellent)
        XCTAssertEqual(result.categories[3], .review)
        XCTAssertEqual(result.categories[4], .reject)
        XCTAssertEqual(result.categories[5], .review)
        XCTAssertEqual(result.categories[6], .reject)
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testAGroupOfFailuresRecommendsNothingAndASharpFrameBeatsABlurredHigherScore() {
        let weights = CullingWeights(sharpness: 0, expression: 0, composition: 0, exposure: 1)
        // Scores are equal (exposure only), but frame 1 is out of focus.
        let result = Culling.evaluate([
            input(1, at: 0, analysis(sharpness: 0.05)),
            input(2, at: 0.2, analysis(sharpness: 0.8)),
            input(3, at: 10_000, analysis(sharpness: 0.05)),
            input(4, at: 10_000.2, analysis(sharpness: 0.1)),
        ], weights: weights)
        XCTAssertEqual(result.groups.count, 2)
        XCTAssertEqual(result.group(of: 1)?.best, 2)
        XCTAssertEqual(result.categories[1], .reject)
        XCTAssertEqual(result.categories[2], .select)
        XCTAssertEqual(result.categories[3], .reject)
        XCTAssertEqual(result.categories[4], .reject)
        XCTAssertTrue(result.groups.allSatisfy(\.isBurst))
    }

    func testUndatedFramesGroupOnlyWhenNearlyIdentical() {
        let result = Culling.evaluate([
            input(1, at: nil, analysis(hash: 0b1111)),
            input(2, at: nil, analysis(hash: 0b1110)),          // 1 bit apart: duplicate
            input(3, at: nil, analysis(hash: 0xFFFF_0000)),     // different
        ], weights: CullingWeights())
        XCTAssertEqual(result.groups.map { Set($0.members) }, [[1, 2]])
        XCTAssertNil(result.group(of: 3))
    }

    func testRecommendations() {
        let weights = CullingWeights(sharpness: 1, expression: 0, composition: 0, exposure: 0)
        let result = Culling.evaluate([
            input(1, at: 0, analysis(sharpness: 0.95)),        // burst A
            input(2, at: 0.2, analysis(sharpness: 0.90)),
            input(3, at: 0.4, analysis(sharpness: 0.85)),
            input(4, at: 100, analysis(sharpness: 0.80)),      // single
            input(5, at: 200, analysis(sharpness: 0.70)),      // burst B
            input(6, at: 200.3, analysis(sharpness: 0.75)),
            input(7, at: 300, analysis(sharpness: 0.05)),      // reject
        ], weights: weights)

        // Best 3 avoids taking three near-identical frames from burst A.
        XCTAssertEqual(Recommendations.best(3, in: result), [1, 4, 6])
        // Asking for more than the distinct frames fills from the groups; rejects never appear.
        XCTAssertEqual(Recommendations.best(100, in: result), [1, 4, 6, 2, 3, 5])
        XCTAssertEqual(Recommendations.best(0, in: result), [])
        XCTAssertEqual(Recommendations.above(score: 80, in: result), [1, 2, 3, 4])
        XCTAssertEqual(Recommendations.bestOfEachBurst(in: result), [1, 6])

        // The photographer's own decisions are respected.
        let overrides: [Int64: CullCategory] = [1: .reject, 7: .select]
        XCTAssertEqual(Recommendations.bestOfEachBurst(in: result, overrides: overrides), [2, 6])
        XCTAssertFalse(Recommendations.best(100, in: result, overrides: overrides).contains(1))
        XCTAssertTrue(Recommendations.best(100, in: result, overrides: overrides).contains(7))
    }

    func testAnalysisCoding() throws {
        let original = analysis(hash: 0xDEAD_BEEF_0123_4567, faces: [face(eyes: nil, quality: nil)])
        let decoded = try JSONDecoder().decode(ImageAnalysis.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.version, ImageAnalysis.currentVersion)
    }
}
