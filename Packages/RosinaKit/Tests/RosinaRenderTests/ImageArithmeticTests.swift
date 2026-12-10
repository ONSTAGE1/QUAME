#if canImport(CoreImage)
import XCTest
import CoreImage
@testable import RosinaRender

/// Checks the arithmetic the retouching tools are built on, on real Core Image.
final class ImageArithmeticTests: XCTestCase {
    let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    func constant(_ r: Double, _ g: Double, _ b: Double) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, alpha: 1, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
    }

    func pixel(_ image: CIImage) -> [Float] {
        var out = [Float](repeating: 0, count: 4)
        out.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: 16, bounds: CGRect(x: 1, y: 1, width: 1, height: 1),
                           format: .RGBAf, colorSpace: nil)
        }
        return out
    }

    func testAddScaled() {
        let p = pixel(ImageArithmetic.addScaled(constant(0.6, 0.5, 0.4), constant(0.2, 0.1, 0.4), by: -1, plus: 0.05))
        XCTAssertEqual(p[0], 0.45, accuracy: 1e-4); XCTAssertEqual(p[1], 0.45, accuracy: 1e-4)
        XCTAssertEqual(p[2], 0.05, accuracy: 1e-4); XCTAssertEqual(p[3], 1, accuracy: 1e-4)
        // Negative results are kept (needed for signed detail layers).
        XCTAssertEqual(pixel(ImageArithmetic.addScaled(constant(0.1, 0.1, 0.1), constant(0.3, 0.3, 0.3), by: -1))[0], -0.2, accuracy: 1e-4)
    }

    func testUniformNoiseStaysInRange() throws {
        let noise = try XCTUnwrap(ImageArithmetic.uniformNoise(extent: CGRect(x: 0, y: 0, width: 64, height: 64)))
        var out = [Float](repeating: 0, count: 64 * 64 * 4)
        out.withUnsafeMutableBytes {
            context.render(noise, toBitmap: $0.baseAddress!, rowBytes: 64 * 16, bounds: noise.extent, format: .RGBAf, colorSpace: nil)
        }
        let reds = stride(from: 0, to: out.count, by: 4).map { out[$0] }
        XCTAssertLessThanOrEqual(reds.max()!, 1.0001)
        XCTAssertGreaterThanOrEqual(reds.min()!, -0.0001)
        XCTAssertEqual(reds.reduce(0, +) / Float(reds.count), 0.5, accuracy: 0.05)
    }

    func testAbsoluteDifferenceAndPack() {
        let d = pixel(ImageArithmetic.absoluteDifference(constant(0.2, 0.7, 0.5), constant(0.5, 0.2, 0.5)))
        XCTAssertEqual(d[0], 0.3, accuracy: 1e-4); XCTAssertEqual(d[1], 0.5, accuracy: 1e-4); XCTAssertEqual(d[2], 0, accuracy: 1e-4)
        let p = pixel(ImageArithmetic.pack(constant(0.1, 0, 0), constant(0.2, 0, 0), constant(0.3, 0, 0)))
        XCTAssertEqual(p, [0.1, 0.2, 0.3, 1].map(Float.init), accuracy: 1e-4)
        let m = pixel(ImageArithmetic.merge(red: constant(0.1, 0.9, 0.9), green: constant(0.9, 0.2, 0.9), blue: constant(0.9, 0.9, 0.3)))
        XCTAssertEqual(m, [0.1, 0.2, 0.3, 1].map(Float.init), accuracy: 1e-4)
    }
}

private func XCTAssertEqual(_ a: [Float], _ b: [Float], accuracy: Float, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
#endif
