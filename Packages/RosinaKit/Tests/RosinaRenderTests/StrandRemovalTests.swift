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
        /// Short curly wisps all along the upper outline (a frizz halo).
        var frizzCount = 0
        /// Strand pixels this close to the head count as roots (part of the hair), not as strands.
        var rootZone = 8.0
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
        for _ in 0..<scene.frizzCount {
            // Upper half of the head, from 10 o'clock to 2 o'clock (CG y points up).
            let angle = CGFloat(0.15 + random.next() * 0.7) * .pi
            let start = CGPoint(x: center.x + cos(angle) * (headRadius - 3), y: center.y + sin(angle) * (headRadius - 3))
            let length = 12 + CGFloat(random.next()) * 16
            let tilt = angle + (CGFloat(random.next()) - 0.5) * 1.4
            let curl = (CGFloat(random.next()) - 0.5) * 2.2
            let end = CGPoint(x: start.x + cos(tilt) * length, y: start.y + sin(tilt) * length)
            let control = CGPoint(x: (start.x + end.x) / 2 + cos(tilt + .pi / 2) * curl * length * 0.4,
                                  y: (start.y + end.y) / 2 + sin(tilt + .pi / 2) * curl * length * 0.4)
            let path = CGMutablePath()
            path.move(to: start)
            path.addQuadCurve(to: end, control: control)
            strands.append((path, 1.0 + CGFloat(random.next()) * 0.6))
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
        try runUnchecked(scene, name: name)
    }

    func runUnchecked(_ scene: Scene, name: String) throws {
        let engine = RenderEngine()
        let drawn = draw(scene)
        let input = CIImage(cgImage: drawn.withStrands)
        let person = CIImage(cgImage: drawn.person)
        let started = Date()
        var result = engine.removeStrands(input, region: CIImage(cgImage: drawn.region),
                                          background: person.applyingFilter("CIColorInvert"),
                                          sensitivity: 0.5, scale: 1)
        if scene.frizzCount > 0 {
            // As the app does: the outline pass after the strand pass, searching the head and the band around it.
            let n = CGFloat(scene.size)
            let outline = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: n, height: n))
            let frizz = engine.removeFrizz(result.image, region: outline, person: person, sensitivity: 0.5, scale: 1)
            result = (frizz.image, frizz.mask)
        }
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
        // Grain kept: a pixel's difference from its right-hand neighbour, as a
        // share of the same in the clean picture. A blurred fill scores near 0.
        func detail(_ a: [UInt8], _ i: Int) -> Double {
            guard i % n < n - 1 else { return 0 }
            return abs(Double(a[i * 4 + 1]) - Double(a[(i + 1) * 4 + 1])) / 255
        }
        var detailAfter = 0.0, detailClean = 0.0
        var strandBefore: [Double] = [], strandAfter: [Double] = [], roots: [Double] = []
        var braid: [Double] = [], elsewhere: [Double] = []
        for i in 0..<(n * n) {
            let dx = Double(i % n) - Double(center.x), dy = Double(n - 1 - i / n) - Double(center.y)
            let nearHead = (dx * dx + dy * dy).squareRoot() < Double(headRadius) + scene.rootZone
            if drawn.strandCoverage[i] > 200 && drawn.braidCoverage[i] == 0 && nearHead {
                roots.append(error(after, clean, i))
            } else if drawn.strandCoverage[i] > 200 && drawn.braidCoverage[i] == 0 {
                strandBefore.append(error(before, clean, i)); strandAfter.append(error(after, clean, i))
                detailAfter += detail(after, i); detailClean += detail(clean, i)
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
            roots (within 8 px of the hair) after mean %.4f; braid change mean %.4f p99 %.4f; other pixels changed %.3f%%; \
            grain kept %.2f
            """, name, elapsed, strandAfter.count, mean(strandBefore), mean(strandAfter),
            percentile(strandAfter, 0.95), percentile(strandAfter, 0.99), mean(roots), mean(braid), percentile(braid, 0.99),
            changedElsewhere * 100, detailAfter / max(detailClean, 1e-9))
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
        if scene.frizzCount > 0 {
            // A dense frizz halo: nearly all of it goes. What is left is short stubs
            // where the frizz meets the hair, which the pass leaves rather than risk
            // cutting into the hair body (it must never damage a real photograph).
            XCTAssertLessThan(mean(strandAfter), 0.1 * mean(strandBefore), report)
        } else {
            XCTAssertLessThan(mean(strandAfter), 0.03, report)
            XCTAssertLessThan(percentile(strandAfter, 0.95), 0.10, report)
        }
        // Not smudged: the rebuilt backdrop keeps the photograph's grain.
        XCTAssertGreaterThan(detailAfter / max(detailClean, 1e-9), 0.7, report)
        // The braid is kept exactly.
        XCTAssertLessThan(mean(braid), 0.01, report)
        // Almost nothing else changes (only a pixel or two around each strand).
        XCTAssertLessThan(changedElsewhere, 0.02, report)
    }

    /// The manual hair brush on a textured backdrop (woven pattern plus
    /// grain): the hair must go and the texture must continue through, not
    /// turn into a smooth smudge.
    func testManualBrushHealsTexture() throws {
        let engine = RenderEngine()
        let n = 600
        var random = Random(state: 7)
        var clean = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let v = 0.5 + 0.12 * sin(Double(x) / 3.1) * sin(Double(y) / 4.3) + 0.15 * Double(y) / Double(n)
                    + (random.next() - 0.5) * 0.06
                let byte = UInt8(max(0, min(255, (v * 255).rounded())))
                let i = (y * n + x) * 4
                clean[i] = byte; clean[i + 1] = UInt8(Double(byte) * 0.9); clean[i + 2] = UInt8(Double(byte) * 0.8)
            }
        }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 80, y: 120))
        path.addCurve(to: CGPoint(x: 520, y: 470), control1: CGPoint(x: 260, y: 60), control2: CGPoint(x: 330, y: 520))
        var hair = clean
        hair.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setStrokeColor(CGColor(colorSpace: sRGB, components: [0.12, 0.08, 0.06, 1])!)
            ctx.setLineWidth(3); ctx.setLineCap(.round); ctx.addPath(path); ctx.strokePath()
        }
        // The brush stroke: 16 px wide along the hair, as painted.
        var brush = [UInt8](repeating: 0, count: n * n)
        var core = [UInt8](repeating: 0, count: n * n)
        for (buffer, width) in [(0, CGFloat(16)), (1, CGFloat(3))] {
            var data = [UInt8](repeating: 0, count: n * n)
            data.withUnsafeMutableBytes { raw in
                let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                ctx.setStrokeColor(gray: 1, alpha: 1); ctx.setLineWidth(width); ctx.setLineCap(.round)
                ctx.addPath(path); ctx.strokePath()
            }
            if buffer == 0 { brush = data } else { core = data }
        }
        let provider = CGDataProvider(data: Data(brush) as CFData)!
        let maskImage = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let input = CIImage(cgImage: makeImage(hair, n: n))
        let started = Date()
        let result = engine.healed(input, target: CIImage(cgImage: maskImage), scale: 1)
        let output = try XCTUnwrap(engine.context.createCGImage(result, from: input.extent, format: .RGBA8, colorSpace: sRGB))
        let elapsed = Date().timeIntervalSince(started)
        let after = bytes(of: output), truth = bytes(of: makeImage(clean, n: n))
        var errors: [Double] = [], detailAfter = 0.0, detailClean = 0.0, outside = 0
        for i in 0..<(n * n) where i % n < n - 1 {
            if brush[i] > 200 {
                errors.append((0..<3).map { abs(Double(after[i * 4 + $0]) - Double(truth[i * 4 + $0])) }.max()! / 255)
                detailAfter += abs(Double(after[i * 4]) - Double(after[(i + 1) * 4]))
                detailClean += abs(Double(truth[i * 4]) - Double(truth[(i + 1) * 4]))
            } else if brush[i] == 0 && abs(Int(after[i * 4]) - Int(truth[i * 4])) > 2 {
                outside += 1
            }
        }
        let darkLeft = zip(errors.indices, errors).filter { core[$0.0] > 0 && $0.1 > 0.25 }.count   // hair still visible
        let mean = errors.reduce(0, +) / Double(errors.count)
        let report = String(format: "[heal-texture] %.2fs. brushed pixels %d, error vs clean mean %.4f; hair pixels left %d; texture kept %.2f; changed outside %d",
                            elapsed, errors.count, mean, darkLeft, detailAfter / max(detailClean, 1e-9), outside)
        print(report)
        save(output, "heal-texture-after")
        XCTAssertEqual(darkLeft, 0, report)
        XCTAssertLessThan(mean, 0.09, report)
        XCTAssertGreaterThan(detailAfter / max(detailClean, 1e-9), 0.75, report)
        XCTAssertLessThan(detailAfter / max(detailClean, 1e-9), 1.35, report)
        XCTAssertEqual(outside, 0, report)
    }

    /// A frizz halo of short, dense, curly wisps all along the top of the
    /// head (as on coily hair against a studio backdrop), plus loose strands.
    func testFrizzHaloIsTidied() throws {
        try run(Scene(backdropTop: 0.86, backdropBottom: 0.74, strandColor: (0.12, 0.08, 0.06),
                      headColor: (0.13, 0.09, 0.07), strandCount: 10, grain: 0.02, frizzCount: 450, rootZone: 10),
                  name: "frizz-halo")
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
