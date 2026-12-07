import XCTest
@testable import RosinaDevelop

final class HistogramTests: XCTestCase {
    private func pixels(_ colors: [(UInt8, UInt8, UInt8)]) -> [UInt8] {
        colors.flatMap { [$0.0, $0.1, $0.2, 255] }
    }

    func testCountsEachChannelAndLuminance() throws {
        let image = pixels([(0, 0, 0), (255, 255, 255), (255, 0, 0), (128, 128, 128)])
        let histogram = try XCTUnwrap(Histogram(rgba: image, pixelCount: 4))
        XCTAssertEqual(histogram.red[255], 2)
        XCTAssertEqual(histogram.red[0], 1)
        XCTAssertEqual(histogram.red[128], 1)
        XCTAssertEqual(histogram.green[0], 2)
        XCTAssertEqual(histogram.blue[255], 1)
        XCTAssertEqual(histogram.luminance[0], 1)
        XCTAssertEqual(histogram.luminance[255], 1)
        XCTAssertEqual(histogram.luminance[128], 1)              // grey stays grey
        XCTAssertEqual(histogram.luminance[53], 1)               // pure red is dark in luminance
        XCTAssertEqual(histogram.red.reduce(0, +), 4)
        XCTAssertEqual(histogram.luminance.reduce(0, +), 4)
        XCTAssertEqual(histogram.clippedShadows, 0.25)
        XCTAssertEqual(histogram.clippedHighlights, 0.5)         // white, and red's clipped channel
        XCTAssertNil(Histogram(rgba: [], pixelCount: 0))
        XCTAssertNil(Histogram(rgba: [1, 2, 3], pixelCount: 1))
    }

    func testDisplayScaleIgnoresClippedEnds() throws {
        // Mostly pure white (a blown sky) plus a spread of mid-tones.
        var colors = Array(repeating: (UInt8(255), UInt8(255), UInt8(255)), count: 1000)
        for value in 60..<160 { colors += Array(repeating: (UInt8(value), UInt8(value), UInt8(value)), count: 5) }
        let histogram = try XCTUnwrap(Histogram(rgba: pixels(colors), pixelCount: colors.count))
        XCTAssertEqual(histogram.displayPeak, 5)
        let heights = histogram.normalised(histogram.luminance)
        XCTAssertEqual(heights[100], 1)
        XCTAssertEqual(heights[255], 1)                          // capped, not 200
        XCTAssertEqual(heights[10], 0)

        // An image with only clipped values still draws.
        let black = try XCTUnwrap(Histogram(rgba: pixels([(0, 0, 0), (0, 0, 0)]), pixelCount: 2))
        XCTAssertEqual(black.displayPeak, 2)
    }
}
