#if canImport(CoreImage)
import XCTest
import CoreImage
import CoreGraphics
@testable import RosinaRender

/// Dust removal must take isolated specks off smooth areas and leave fine,
/// dense detail (lace, braids, weave) exactly as it is.
final class DustRemovalTests: XCTestCase {
    struct Random {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
        }
    }

    func testSpecksGoLaceStays() throws {
        let n = 1000
        var random = Random(state: 11)
        var clean = [Double](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n { clean[y * n + x] = 0.78 - 0.18 * Double(y) / Double(n) + (random.next() - 0.5) * 0.03 } }
        // "Lace": dense dark dots on the right; "weave": fine stripes at the bottom left.
        func inLace(_ x: Int, _ y: Int) -> Bool { x >= 600 && x < 950 && y >= 100 && y < 500 }
        func inWeave(_ x: Int, _ y: Int) -> Bool { x >= 50 && x < 450 && y >= 650 && y < 950 }
        for y in 0..<n {
            for x in 0..<n {
                if inLace(x, y) {
                    let dx = Double(x % 9) - 4, dy = Double(y % 9) - 4
                    if dx * dx + dy * dy < 5 { clean[y * n + x] -= 0.35 }
                }
                if inWeave(x, y) && (x + y / 3) % 5 == 0 { clean[y * n + x] -= 0.2 }
            }
        }
        // Dust: soft dark blobs on the smooth area.
        var dirty = clean
        var speck = [Bool](repeating: false, count: n * n)
        let centres = (0..<24).map { _ in (40 + random.next() * 500, 40 + random.next() * 560, 1.5 + random.next() * 3, 0.10 + random.next() * 0.15) }
        for (cx, cy, r, depth) in centres {
            for y in max(0, Int(cy - 3 * r))..<min(n, Int(cy + 3 * r) + 1) {
                for x in max(0, Int(cx - 3 * r))..<min(n, Int(cx + 3 * r) + 1) {
                    let d2 = (Double(x) - cx) * (Double(x) - cx) + (Double(y) - cy) * (Double(y) - cy)
                    let k = exp(-d2 / (2 * r * r))
                    dirty[y * n + x] -= depth * k
                    if k > 0.3 { speck[y * n + x] = true }
                }
            }
        }
        func image(_ v: [Double]) -> CGImage {
            let bytes = v.flatMap { value -> [UInt8] in
                let b = UInt8(max(0, min(255, (value * 255).rounded()))); return [b, b, b, 255]
            }
            return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil,
                           shouldInterpolate: false, intent: .defaultIntent)!
        }
        let engine = RenderEngine()
        let input = CIImage(cgImage: image(dirty))
        let result = engine.removeDust(input, sensitivity: 1, scale: 1)
        let out = try XCTUnwrap(engine.context.createCGImage(result.image, from: input.extent, format: .RGBA8,
                                                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
        var after = [UInt8](repeating: 0, count: n * n * 4)
        after.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(out, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var speckError: [Double] = [], speckBefore: [Double] = []
        var laceChanged = 0, laceCount = 0, weaveChanged = 0, weaveCount = 0, otherChanged = 0, otherCount = 0
        for i in 0..<(n * n) {
            let x = i % n, y = i / n
            let a = Double(after[i * 4]) / 255
            let before = max(0, min(1, dirty[i])), truth = max(0, min(1, clean[i]))
            let moved = abs(a - (before * 255).rounded() / 255) > 2.5 / 255
            if speck[i] { speckError.append(abs(a - truth)); speckBefore.append(abs(before - truth)) }
            else if inLace(x, y) { laceCount += 1; if moved { laceChanged += 1 } }
            else if inWeave(x, y) { weaveCount += 1; if moved { weaveChanged += 1 } }
            else { otherCount += 1; if moved { otherChanged += 1 } }
        }
        let mean = { (v: [Double]) in v.reduce(0, +) / Double(max(v.count, 1)) }
        let report = String(format: "[dust] speck error before %.3f after %.4f; lace changed %.3f%%, weave changed %.3f%%, elsewhere %.3f%%",
                            mean(speckBefore), mean(speckError), 100 * Double(laceChanged) / Double(laceCount),
                            100 * Double(weaveChanged) / Double(weaveCount), 100 * Double(otherChanged) / Double(otherCount))
        print(report)
        XCTAssertLessThan(mean(speckError), 0.03, report)
        XCTAssertLessThan(Double(laceChanged) / Double(laceCount), 0.002, report)
        XCTAssertLessThan(Double(weaveChanged) / Double(weaveCount), 0.002, report)
        XCTAssertLessThan(Double(otherChanged) / Double(otherCount), 0.02, report)
    }
}
#endif
