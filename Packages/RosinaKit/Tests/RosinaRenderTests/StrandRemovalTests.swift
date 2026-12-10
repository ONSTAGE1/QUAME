#if canImport(CoreImage) && canImport(Vision) && canImport(ImageIO)
import XCTest
import CoreImage
import CoreGraphics
import ImageIO
@testable import RosinaRender
import RosinaDevelop

/// Runs the real flyaway removal on a synthetic portrait whose clean
/// background is known, and measures what is left of the strands.
///
/// Set `ROSINA_TEST_OUTPUT` to a folder to also write the before, after and
/// zoomed crops as PNG files for inspection.
final class StrandRemovalTests: XCTestCase {

    struct Scene {
        var size = 1200
        var backdropTop: Double      // sRGB grey at the top
        var backdropBottom: Double
        var strandColor: (Double, Double, Double)
        var headColor: (Double, Double, Double)
        var strandCount = 26
        var grain = 0.03
    }

    /// A deterministic random generator, so every run draws the same picture.
    struct Random {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
        }
    }

    struct Drawn {
        var clean: CGImage      // the photograph without flyaways
        var withStrands: CGImage
        var strandCoverage: [UInt8]
        var braidCoverage: [UInt8]
        var person: CGImage     // white = person
        var region: CGImage     // white = where to search
    }

    let center = CGPoint(x: 600, y: 520)
    let headRadius: CGFloat = 230

    func draw(_ scene: Scene) -> Drawn {
        let n = scene.size
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        var random = Random(state: 42)
        // Backdrop: vertical gradient with film-like grain.
        for y in 0..<n {
            let t = Double(y) / Double(n - 1)
            let grey = scene.backdropTop * (1 - t) + scene.backdropBottom * t
            for x in 0..<n {
                let v = grey + (random.next() - 0.5) * scene.grain
                let i = (y * n + x) * 4
                let byte = UInt8(max(0, min(255, (v * 255).rounded())))
                pixels[i] = byte; pixels[i + 1] = byte; pixels[i + 2] = byte; pixels[i + 3] = 255
            }
        }
        func context(_ data: UnsafeMutableRawPointer?, grey: Bool = false) -> CGContext {
            grey
                ? CGContext(data: data, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                : CGContext(data: data, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        }
        // Head and hair mass, with texture.
        let headRect = CGRect(x: center.x - headRadius, y: center.y - headRadius, width: headRadius * 2, height: headRadius * 2)
        pixels.withUnsafeMutableBytes { buffer in
            let ctx = context(buffer.baseAddress)
            let c = scene.headColor
            ctx.setFillColor(CGColor(colorSpace: sRGB, components: [c.0, c.1, c.2, 1])!)
            ctx.fillEllipse(in: headRect)
        }
        for y in 0..<n {
            for x in 0..<n {
                let dx = CGFloat(x) - center.x, dy = CGFloat(n - 1 - y) - center.y
                guard dx * dx + dy * dy < (headRadius - 1) * (headRadius - 1) else { continue }
                let i = (y * n + x) * 4
                let d = Int((random.next() - 0.5) * 30)
                for k in 0..<3 { pixels[i + k] = UInt8(max(0, min(255, Int(pixels[i + k]) + d))) }
            }
        }
        // A braid hanging out of the silhouette: thick, must be kept.
        let braid = CGMutablePath()
        braid.move(to: CGPoint(x: center.x + headRadius * 0.6, y: center.y - headRadius * 0.75))
        braid.addCurve(to: CGPoint(x: center.x + headRadius + 120, y: center.y - headRadius - 140),
                       control1: CGPoint(x: center.x + headRadius + 20, y: center.y - headRadius * 0.9),
                       control2: CGPoint(x: center.x + headRadius + 60, y: center.y - headRadius - 60))
        pixels.withUnsafeMutableBytes { buffer in
            let ctx = context(buffer.baseAddress)
            let c = scene.headColor
            ctx.setStrokeColor(CGColor(colorSpace: sRGB, components: [c.0, c.1, c.2, 1])!)
            ctx.setLineWidth(16); ctx.setLineCap(.round)
            ctx.addPath(braid); ctx.strokePath()
        }
        let clean = makeImage(pixels, n: n)

        // Flyaways: thin curved strands leaving the head, 1.2 to 3 px wide.
        var strands: [(CGPath, CGFloat)] = []
        for k in 0..<scene.strandCount {
            let angle = CGFloat(k) / CGFloat(scene.strandCount) * .pi * 1.6 + 0.35 * .pi
            let start = CGPoint(x: center.x + cos(angle) * (headRadius - 6), y: center.y + sin(angle) * (headRadius - 6))
            let length = 70 + CGFloat(random.next()) * 130
            let bend = (CGFloat(random.next()) - 0.5) * 1.2
            let end = CGPoint(x: center.x + cos(angle + bend * 0.3) * (headRadius + length),
                              y: center.y + sin(angle + bend * 0.3) * (headRadius + length))
            let mid = CGPoint(x: center.x + cos(angle - bend * 0.2) * (headRadius + length * 0.5),
                              y: center.y + sin(angle - bend * 0.2) * (headRadius + length * 0.5))
            let path = CGMutablePath()
            path.move(to: start)
            path.addQuadCurve(to: end, control: mid)
            strands.append((path, 1.2 + CGFloat(random.next()) * 1.8))
        }
        var withStrands = pixels
        withStrands.withUnsafeMutableBytes { buffer in
            let ctx = context(buffer.baseAddress)
            let c = scene.strandColor
            ctx.setStrokeColor(CGColor(colorSpace: sRGB, components: [c.0, c.1, c.2, 0.9])!)
            ctx.setLineCap(.round)
            for (path, width) in strands { ctx.setLineWidth(width); ctx.addPath(path); ctx.strokePath() }
        }
        var strandCoverage = [UInt8](repeating: 0, count: n * n)
        strandCoverage.withUnsafeMutableBytes { buffer in
            let ctx = context(buffer.baseAddress, grey: true)
            ctx.setStrokeColor(gray: 1, alpha: 1); ctx.setLineCap(.round)
            for (path, width) in strands { ctx.setLineWidth(width); ctx.addPath(path); ctx.strokePath() }
            ctx.setFillColor(gray: 0, alpha: 1); ctx.fillEllipse(in: headRect)   // only outside the head counts
        }
        var braidCoverage = [UInt8](repeating: 0, count: n * n)
        braidCoverage.withUnsafeMutableBytes { buffer in
            let ctx = context(buffer.baseAddress, grey: true)
            ctx.setStrokeColor(gray: 1, alpha: 1); ctx.setLineWidth(12); ctx.setLineCap(.round)  // interior only
            ctx.addPath(braid); ctx.strokePath()
            ctx.setFillColor(gray: 0, alpha: 1); ctx.fillEllipse(in: headRect)
        }
        // What Vision would give: the head (the braid is left out on purpose,
        // the harder case). The search band reaches 200 px outside it.
        func mask(_ draw: (CGContext) -> Void) -> CGImage {
            var data = [UInt8](repeating: 0, count: n * n)
            data.withUnsafeMutableBytes { draw(context($0.baseAddress, grey: true)) }
            let provider = CGDataProvider(data: Data(data) as CFData)!
            return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                           space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        let person = mask { $0.setFillColor(gray: 1, alpha: 1); $0.fillEllipse(in: headRect) }
        let region = mask {
            $0.setFillColor(gray: 1, alpha: 1); $0.fillEllipse(in: headRect.insetBy(dx: -200, dy: -200))
            $0.setFillColor(gray: 0, alpha: 1); $0.fillEllipse(in: headRect)
        }
        return Drawn(clean: clean, withStrands: makeImage(withStrands, n: n), strandCoverage: strandCoverage,
                     braidCoverage: braidCoverage, person: person, region: region)
    }

    func makeImage(_ pixels: [UInt8], n: Int) -> CGImage {
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    func bytes(of image: CGImage) -> [UInt8] {
        let n = image.width
        var out = [UInt8](repeating: 0, count: n * image.height * 4)
        out.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: n, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: image.height))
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

    func run(_ scene: Scene, name: String) throws {
        // These describe what the rebuilt flyaway removal must achieve. The
        // current method fails them (grain is taken for hair), which is why
        // it is switched off in the app; they run once it is switched back on.
        try XCTSkipUnless(Retouching.automaticFlyawayRemovalEnabled || ProcessInfo.processInfo.environment["ROSINA_FLYAWAY_TESTS"] != nil,
                          "automatic flyaway removal is switched off")
        try runUnchecked(scene, name: name)
    }

    func runUnchecked(_ scene: Scene, name: String) throws {
        let engine = RenderEngine()
        let drawn = draw(scene)
        let input = CIImage(cgImage: drawn.withStrands)
        let person = CIImage(cgImage: drawn.person)
        let started = Date()
        let result = engine.removeStrands(input, region: CIImage(cgImage: drawn.region),
                                          background: person.applyingFilter("CIColorInvert"),
                                          sensitivity: 0.5, scale: 1)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let output = try XCTUnwrap(engine.context.createCGImage(result.image, from: input.extent,
                                                               format: .RGBA8, colorSpace: sRGB))
        let elapsed = Date().timeIntervalSince(started)

        let n = scene.size
        let clean = bytes(of: drawn.clean), before = bytes(of: drawn.withStrands), after = bytes(of: output)
        // CGImage rows run top-down; coverage buffers from CGContext are top-down too.
        func error(_ a: [UInt8], _ b: [UInt8], _ i: Int) -> Double {
            (0..<3).map { abs(Double(a[i * 4 + $0]) - Double(b[i * 4 + $0])) }.max()! / 255
        }
        var strandBefore: [Double] = [], strandAfter: [Double] = [], roots: [Double] = []
        var braid: [Double] = [], elsewhere: [Double] = []
        for i in 0..<(n * n) {
            let dx = Double(i % n) - Double(center.x), dy = Double(n - 1 - i / n) - Double(center.y)
            let nearHead = (dx * dx + dy * dy).squareRoot() < Double(headRadius) + 8
            if drawn.strandCoverage[i] > 200 && drawn.braidCoverage[i] == 0 && nearHead {
                roots.append(error(after, clean, i))
            } else if drawn.strandCoverage[i] > 200 && drawn.braidCoverage[i] == 0 {
                strandBefore.append(error(before, clean, i)); strandAfter.append(error(after, clean, i))
            } else if drawn.braidCoverage[i] > 200 {
                braid.append(error(after, before, i))
            } else {
                elsewhere.append(error(after, before, i))
            }
        }
        func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(max(v.count, 1)) }
        func percentile(_ v: [Double], _ p: Double) -> Double {
            let s = v.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * p))]
        }
        let changedElsewhere = Double(elsewhere.filter { $0 > 2.0 / 255 }.count) / Double(elsewhere.count)
        let report = String(format: """
            [%@] %.2fs. strand pixels: %d, error vs. clean background before %.3f, after mean %.4f p95 %.4f p99 %.4f; \
            roots (within 8 px of the hair) after mean %.4f; braid change mean %.4f p99 %.4f; other pixels changed %.3f%%
            """, name, elapsed, strandAfter.count, mean(strandBefore), mean(strandAfter),
            percentile(strandAfter, 0.95), percentile(strandAfter, 0.99), mean(roots), mean(braid), percentile(braid, 0.99),
            changedElsewhere * 100)
        print(report)

        save(drawn.withStrands, "\(name)-1-before")
        save(output, "\(name)-2-after")
        save(drawn.clean, "\(name)-3-truth")
        if let mask = engine.context.createCGImage(result.mask, from: input.extent) { save(mask, "\(name)-4-removed-mask") }
        // 3× crop of the upper left, where strands are dense.
        let crop = CGRect(x: 180, y: 120, width: 360, height: 300)
        for (image, label) in [(drawn.withStrands, "before"), (output, "after")] {
            if let part = image.cropping(to: crop) {
                let zoomed = CIImage(cgImage: part).samplingNearest().transformed(by: CGAffineTransform(scaleX: 3, y: 3))
                if let big = engine.context.createCGImage(zoomed, from: zoomed.extent) { save(big, "\(name)-5-zoom-\(label)") }
            }
        }

        if scene.strandCount == 0 {
            // Nothing to remove: grain must never be taken for hair.
            XCTAssertLessThan(changedElsewhere, 0.001, report)
            return
        }
        // The strands are gone: what is left matches the true background to
        // within the backdrop's own grain on nearly every pixel.
        XCTAssertGreaterThan(mean(strandBefore), 0.15, "test strands should be clearly visible")
        XCTAssertLessThan(mean(strandAfter), 0.03, report)
        XCTAssertLessThan(percentile(strandAfter, 0.95), 0.10, report)
        // The braid is kept exactly.
        XCTAssertLessThan(mean(braid), 0.01, report)
        // Almost nothing else changes (only a pixel or two around each strand).
        XCTAssertLessThan(changedElsewhere, 0.02, report)
    }

    func testDarkFlyawaysOnLightBackdrop() throws {
        try run(Scene(backdropTop: 0.82, backdropBottom: 0.62, strandColor: (0.16, 0.10, 0.07),
                      headColor: (0.18, 0.12, 0.09)), name: "dark-on-light")
    }

    func testLightFlyawaysOnDarkBackdrop() throws {
        try run(Scene(backdropTop: 0.10, backdropBottom: 0.22, strandColor: (0.86, 0.74, 0.52),
                      headColor: (0.80, 0.66, 0.44)), name: "blonde-on-dark")
    }

    func testGrainAloneIsLeftAlone() throws {
        try run(Scene(backdropTop: 0.55, backdropBottom: 0.35, strandColor: (0, 0, 0),
                      headColor: (0.14, 0.10, 0.08), strandCount: 0, grain: 0.08), name: "grain-only")
    }

    func testDarkFlyawaysOnMidGreyBackdrop() throws {
        try run(Scene(backdropTop: 0.48, backdropBottom: 0.40, strandColor: (0.12, 0.08, 0.06),
                      headColor: (0.14, 0.10, 0.08)), name: "dark-on-grey")
    }
}
#endif
