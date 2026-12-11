#if canImport(CoreImage) && canImport(ImageIO)
import XCTest
import CoreImage
import CoreGraphics
import ImageIO
@testable import RosinaRender

/// Runs wrinkle straightening on a synthetic creased garment whose pressed
/// version is known, and measures what is left of the creases and what
/// happened to the weave, a printed logo, printed text and the background.
///
/// Set `ROSINA_TEST_OUTPUT` to a folder to also write the images as PNG files.
final class FabricStraighteningTests: XCTestCase {

    let n = 800
    let garment = CGRect(x: 150, y: 150, width: 500, height: 600)       // top-down pixels
    let logo = CGRect(x: 300, y: 250, width: 80, height: 80)
    let text = CGRect(x: 420, y: 500, width: 180, height: 40)

    struct Crease { var angle: Double; var offset: Double; var width: Double; var depth: Double }

    let creases: [Crease] = [
        Crease(angle: 0.35, offset: 120, width: 10, depth: -0.35),
        Crease(angle: 0.35, offset: 180, width: 14, depth: 0.12),
        Crease(angle: -0.5, offset: 420, width: 8, depth: -0.3),
        Crease(angle: 1.2, offset: 520, width: 18, depth: -0.25),
        Crease(angle: 0.9, offset: 300, width: 12, depth: 0.15),
        Crease(angle: -1.1, offset: 640, width: 9, depth: -0.28),
    ]

    func shading(_ x: Int, _ y: Int) -> Double {
        var s = 1.0
        for c in creases {
            let d = Double(x) * sin(c.angle) + Double(y) * cos(c.angle) - c.offset
            s *= 1 + c.depth * exp(-d * d / (2 * c.width * c.width))
        }
        return s
    }

    func inside(_ r: CGRect, _ x: Int, _ y: Int, inset: CGFloat = 0) -> Bool {
        r.insetBy(dx: inset, dy: inset).contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5))
    }

    struct Fabric {
        var colour: (Double, Double, Double)
        var printColour: (Double, Double, Double)   // the striped "text"
        var noise: Double                           // sensor noise, ± in sRGB
        var second: (Double, Double, Double)? = nil  // right half, when two-tone
    }

    /// Deterministic per-pixel noise in −0.5...0.5, the same with or without creases.
    func noise(_ x: Int, _ y: Int) -> Double {
        var h = UInt64(x &* 73856093) ^ UInt64(y &* 19349663) ^ 0x9E3779B97F4A7C15
        h = (h ^ (h >> 30)) &* 0xBF58476D1CE4E5B9
        h = (h ^ (h >> 27)) &* 0x94D049BB133111EB
        h ^= h >> 31
        return Double(h & 0xFFFFFF) / Double(0xFFFFFF) - 0.5
    }

    /// Pixels (sRGB bytes, top-down) of the garment with or without creases.
    func draw(_ fabric: Fabric, creased: Bool) -> [UInt8] {
        var px = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                var rgb = (0.85, 0.85, 0.85)
                if inside(garment, x, y) {
                    let weave = (x + y) % 2 == 0 ? 1.06 : 0.94
                    let s = creased ? shading(x, y) : 1
                    let c = x >= Int(garment.midX) ? (fabric.second ?? fabric.colour) : fabric.colour
                    let grain = 1 + fabric.noise * noise(x, y) / max(c.1, 0.01)
                    rgb = (c.0 * weave * s * grain, c.1 * weave * s * grain, c.2 * weave * s * grain)
                    if inside(logo, x, y) { rgb = (0.80, 0.15, 0.15) }
                    if inside(text, x, y), (y - Int(text.minY)) % 8 < 4 { rgb = fabric.printColour }
                }
                let i = (y * n + x) * 4
                px[i] = UInt8(max(0, min(255, (rgb.0 * 255).rounded())))
                px[i + 1] = UInt8(max(0, min(255, (rgb.1 * 255).rounded())))
                px[i + 2] = UInt8(max(0, min(255, (rgb.2 * 255).rounded())))
            }
        }
        return px
    }

    func image(_ px: [UInt8]) -> CGImage {
        CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent)!
    }

    func bytes(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: n * n * 4)
        out.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        return out
    }

    func save(_ image: CGImage, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ROSINA_TEST_OUTPUT"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    func testCreasesAreStraightenedOnNavy() throws {
        try run(Fabric(colour: (0.20, 0.30, 0.55), printColour: (0.04, 0.04, 0.05), noise: 0), name: "fabric")
    }

    func testCreasesAreStraightenedOnBlack() throws {
        try run(Fabric(colour: (0.07, 0.07, 0.08), printColour: (0.92, 0.92, 0.90), noise: 0.012), name: "fabric-black")
    }

    func testCreasesAreStraightenedOnTwoTone() throws {
        try run(Fabric(colour: (0.20, 0.30, 0.55), printColour: (0.04, 0.04, 0.05), noise: 0.006,
                       second: (0.78, 0.70, 0.56)), name: "fabric-two-tone")
    }

    func testCreasesAreStraightenedOnBlackAndWhite() throws {
        try run(Fabric(colour: (0.07, 0.07, 0.08), printColour: (0.05, 0.05, 0.06), noise: 0.01,
                       second: (0.88, 0.88, 0.86)), name: "fabric-black-white")
    }

    func run(_ fabric: Fabric, name: String) throws {
        let engine = RenderEngine()
        let creasedPixels = draw(fabric, creased: true), pressedPixels = draw(fabric, creased: false)
        let creased = image(creasedPixels)
        let input = CIImage(cgImage: creased)
        // Garment mask in Core Image coordinates (origin bottom-left), slightly soft.
        let maskRect = CGRect(x: garment.minX, y: CGFloat(n) - garment.maxY, width: garment.width, height: garment.height)
        let mask = CIImage(color: .white).cropped(to: maskRect)
            .composited(over: CIImage(color: .black).cropped(to: input.extent))
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5]).cropped(to: input.extent)

        let started = Date()
        let result = engine.straightenFabric(input, mask: mask, amount: 1, foldSize: 0.4, scale: 1)
        let output = try XCTUnwrap(engine.context.createCGImage(result, from: input.extent, format: .RGBA8,
                                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
        let elapsed = Date().timeIntervalSince(started)
        save(creased, name + "-1-before"); save(output, name + "-2-after"); save(image(pressedPixels), name + "-3-truth")

        let after = bytes(output), before = creasedPixels, truth = pressedPixels
        func err(_ a: [UInt8], _ b: [UInt8], _ i: Int) -> Double {
            (0..<3).map { abs(Double(a[i * 4 + $0]) - Double(b[i * 4 + $0])) }.max()! / 255
        }
        var creaseBefore: [Double] = [], creaseAfter: [Double] = []
        var weaveAfter = 0.0, weaveTruth = 0.0
        var logoChange: [Double] = [], textChange: [Double] = [], outsideChange: [Double] = []
        var sumAfter = (0.0, 0.0, 0.0), sumTruth = (0.0, 0.0, 0.0)
        for y in 0..<n {
            for x in 0..<n - 1 {
                let i = y * n + x
                if inside(garment, x, y, inset: 12), !inside(logo.insetBy(dx: -12, dy: -12), x, y),
                   !inside(text.insetBy(dx: -12, dy: -12), x, y),
                   fabric.second == nil || abs(x - Int(garment.midX)) > 8 {
                    if abs(shading(x, y) - 1) > 0.05 {
                        creaseBefore.append(err(before, truth, i)); creaseAfter.append(err(after, truth, i))
                    }
                    weaveAfter += abs(Double(after[i * 4 + 2]) - Double(after[(i + 1) * 4 + 2]))
                    weaveTruth += abs(Double(truth[i * 4 + 2]) - Double(truth[(i + 1) * 4 + 2]))
                    sumAfter.0 += Double(after[i * 4]); sumAfter.1 += Double(after[i * 4 + 1]); sumAfter.2 += Double(after[i * 4 + 2])
                    sumTruth.0 += Double(truth[i * 4]); sumTruth.1 += Double(truth[i * 4 + 1]); sumTruth.2 += Double(truth[i * 4 + 2])
                }
                if inside(logo, x, y, inset: 2) { logoChange.append(err(after, before, i)) }
                if inside(text, x, y, inset: 2) { textChange.append(err(after, before, i)) }
                if !inside(garment.insetBy(dx: -4, dy: -4), x, y) { outsideChange.append(err(after, before, i)) }
            }
        }
        let colourShift = abs(sumAfter.2 / max(sumAfter.0 + sumAfter.1 + sumAfter.2, 1)
                              - sumTruth.2 / max(sumTruth.0 + sumTruth.1 + sumTruth.2, 1))
        let brightnessShift = abs((sumAfter.0 + sumAfter.1 + sumAfter.2) / max(sumTruth.0 + sumTruth.1 + sumTruth.2, 1) - 1)
        func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(max(v.count, 1)) }
        func p95(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[Int(Double(v.count - 1) * 0.95)] }
        let summary = String(format: "[%@] %.2fs. crease pixels %d: error vs pressed before mean %.4f p95 %.4f, after mean %.4f p95 %.4f; weave kept %.2f; logo change %.4f; text change %.4f; outside max %.4f; colour shift %.4f; brightness shift %.3f",
                             name, elapsed, creaseBefore.count, mean(creaseBefore), p95(creaseBefore), mean(creaseAfter), p95(creaseAfter),
                             weaveAfter / max(weaveTruth, 1), mean(logoChange), mean(textChange),
                             outsideChange.max() ?? 0, colourShift, brightnessShift)
        print(summary)

        XCTAssertLessThan(mean(creaseAfter), mean(creaseBefore) * 0.3, summary)
        XCTAssertLessThan(p95(creaseAfter), p95(creaseBefore) * 0.4, summary)
        XCTAssertGreaterThan(weaveAfter / max(weaveTruth, 1), 0.8, summary)
        XCTAssertLessThan(weaveAfter / max(weaveTruth, 1), 1.25, summary)
        XCTAssertLessThan(mean(logoChange), 0.02, summary)
        XCTAssertLessThan(mean(textChange), 0.03, summary)
        XCTAssertLessThanOrEqual(outsideChange.max() ?? 0, 2.0 / 255, summary)
        XCTAssertLessThan(colourShift, 0.01, summary)
        XCTAssertLessThan(brightnessShift, 0.06, summary)
    }
}
#endif
