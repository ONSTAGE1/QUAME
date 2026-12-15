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

    /// The creases of this garment: thick cloth (fur) folds wider.
    func folds(_ fabric: Fabric) -> [Crease] {
        (creases + fabric.extraCreases).map {
            Crease(angle: $0.angle, offset: $0.offset, width: $0.width * fabric.foldWidth, depth: $0.depth)
        }
    }

    func fold(_ c: Crease, _ x: Int, _ y: Int) -> Double {
        let d = Double(x) * sin(c.angle) + Double(y) * cos(c.angle) - c.offset
        return 1 + c.depth * exp(-d * d / (2 * c.width * c.width))
    }

    func shading(_ fabric: Fabric, _ x: Int, _ y: Int) -> Double {
        var s = 1.0
        for c in folds(fabric) { s *= fold(c, x, y) }
        return s
    }

    func toLinear(_ v: Double) -> Double {
        let c = max(0, min(1, v)); return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    func toSRGB(_ v: Double) -> Double {
        let c = max(0, min(1, v)); return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }
    /// The broad sheen of a glossy garment (form lighting), in pressed and creased alike.
    func sheenAt(_ x: Int, _ y: Int) -> Double {
        exp(-(pow(Double(x) - 380, 2) + pow(Double(y) - 380, 2)) / (2 * 160 * 160))
    }
    /// Crease highlights (linear light): a dark crease lights up on its flank,
    /// a raised fold on its ridge.
    func specular(_ fabric: Fabric, _ x: Int, _ y: Int) -> Double {
        guard let g = fabric.gloss else { return 0 }
        var h = 0.0
        for c in folds(fabric) {
            let d = Double(x) * sin(c.angle) + Double(y) * cos(c.angle) - c.offset
            let centre = c.depth < 0 ? 0.9 * c.width : 0
            let sigma = (c.depth < 0 ? g.valley : g.ridge) * c.width
            h += g.specular * (0.6 + 0.4 * abs(c.depth) / 0.35) * exp(-(d - centre) * (d - centre) / (2 * sigma * sigma))
        }
        return h
    }

    /// Velvet pile catches the light where a fold turns away (both flanks of a
    /// crease): a soft band in the fabric's own colour. 0 when not velvet.
    func pileRim(_ fabric: Fabric, _ x: Int, _ y: Int) -> Double {
        guard fabric.velvet != nil else { return 0 }
        var h = 0.0
        for c in folds(fabric) {
            let d = Double(x) * sin(c.angle) + Double(y) * cos(c.angle) - c.offset
            let sigma = 0.55 * c.width, centre = 1.3 * c.width
            let strength = 0.6 + 0.4 * abs(c.depth) / 0.35
            h += strength * (exp(-(d - centre) * (d - centre) / (2 * sigma * sigma)) + exp(-(d + centre) * (d + centre) / (2 * sigma * sigma)))
        }
        return h
    }

    func inside(_ r: CGRect, _ x: Int, _ y: Int, inset: CGFloat = 0) -> Bool {
        r.insetBy(dx: inset, dy: inset).contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5))
    }

    struct Fabric {
        var colour: (Double, Double, Double)
        var printColour: (Double, Double, Double)   // the striped "text"
        var noise: Double                           // sensor noise, ± in sRGB
        var second: (Double, Double, Double)? = nil  // right half, when two-tone
        var pattern: ((Int, Int) -> (Double, Double, Double))? = nil   // woven or printed, overrides both
        var grain: Double = 0                        // leather grain, multiplies the cloth (not prints)
        var gloss: Gloss? = nil
        var velvet: Velvet? = nil
        var extraCreases: [Crease] = []
        var foldWidth = 1.0                          // crease widths × this (thick cloth)
        var foldSize = 0.4                           // the Fold Size setting used
        var checkCreases = true                      // false: assert only prints, outside, flat, weave, colour, brightness
    }

    struct Gloss {
        var sheen: Double          // linear peak of the broad sheen (pressed and creased)
        var specular: Double       // linear peak of a crease highlight (creased only)
        var valley = 0.35          // highlight sigma / crease width, dark creases (on the lit flank)
        var ridge = 0.40           // the same, raised folds (on the ridge)
    }

    struct Velvet {
        var rim: Double            // the fold's pile sheen, as a gain on the cloth colour (linear)
        var whiteRim: Double       // and as white light added (linear)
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
                    let s = creased ? shading(fabric, x, y) : 1
                    let c = fabric.pattern?(x, y) ?? (x >= Int(garment.midX) ? (fabric.second ?? fabric.colour) : fabric.colour)
                    let grain = 1 + fabric.noise * noise(x, y) / max(c.1, 0.01)
                    let leather = 1 + fabric.grain * noise(x / 2, y / 2 + 2000)
                    rgb = (c.0 * weave * s * grain * leather, c.1 * weave * s * grain * leather, c.2 * weave * s * grain * leather)
                    // Prints are on the cloth, so they fold with it.
                    if inside(logo, x, y) { rgb = (0.80 * s, 0.15 * s, 0.15 * s) }
                    if inside(text, x, y), (y - Int(text.minY)) % 8 < 4 {
                        rgb = (fabric.printColour.0 * s, fabric.printColour.1 * s, fabric.printColour.2 * s)
                    }
                    // Gloss: added in linear light (white light), over prints too, as the coating is.
                    if let g = fabric.gloss {
                        let add = g.sheen * sheenAt(x, y) + (creased ? specular(fabric, x, y) : 0)
                        rgb = (toSRGB(toLinear(rgb.0) + add), toSRGB(toLinear(rgb.1) + add), toSRGB(toLinear(rgb.2) + add))
                    }
                    // Velvet: folds light up in the pile's own colour, over prints too (flocked).
                    if let v = fabric.velvet, creased {
                        let h = pileRim(fabric, x, y), g = 1 + v.rim * h, w = v.whiteRim * h
                        rgb = (toSRGB(toLinear(rgb.0) * g + w), toSRGB(toLinear(rgb.1) * g + w), toSRGB(toLinear(rgb.2) * g + w))
                    }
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

    func testCreasesAreStraightenedOnStripes() throws {
        try run(Fabric(colour: (0.20, 0.30, 0.55), printColour: (0.04, 0.04, 0.05), noise: 0.006,
                       pattern: { x, _ in (x / 16) % 2 == 0 ? (0.20, 0.30, 0.55) : (0.90, 0.90, 0.88) }), name: "fabric-stripes")
    }

    func testCreasesAreStraightenedOnPinstripes() throws {
        try run(Fabric(colour: (0.12, 0.14, 0.22), printColour: (0.90, 0.90, 0.88), noise: 0.006,
                       pattern: { x, _ in x % 12 < 2 ? (0.80, 0.80, 0.80) : (0.12, 0.14, 0.22) }), name: "fabric-pinstripes")
    }

    func testCreasesAreStraightenedOnGingham() throws {
        try run(Fabric(colour: (0.95, 0.95, 0.95), printColour: (0.04, 0.04, 0.05), noise: 0.006,
                       pattern: { x, y in
                           let a = (x / 20) % 2 == 0, b = (y / 20) % 2 == 0
                           return a && b ? (0.20, 0.32, 0.65) : (a || b ? (0.58, 0.68, 0.86) : (0.95, 0.95, 0.95))
                       }), name: "fabric-gingham")
    }

    func testCreasesAreStraightenedOnPolkaDotPrint() throws {
        try run(Fabric(colour: (0.93, 0.89, 0.80), printColour: (0.04, 0.04, 0.05), noise: 0.006,
                       pattern: { x, y in
                           let cx = (x / 50) * 50 + 25, cy = (y / 50) * 50 + 25
                           guard (x - cx) * (x - cx) + (y - cy) * (y - cy) < 14 * 14 else { return (0.93, 0.89, 0.80) }
                           switch (x / 50 + y / 50) % 3 {
                           case 0: return (0.80, 0.18, 0.20)
                           case 1: return (0.20, 0.55, 0.30)
                           default: return (0.85, 0.65, 0.15)
                           }
                       }), name: "fabric-polka")
    }

    /// Rib knit: raised ribs every 8 px with shadows between, and stitch rows.
    func testCreasesAreStraightenedOnRibKnit() throws {
        try run(Fabric(colour: (0.62, 0.58, 0.52), printColour: (0.10, 0.10, 0.12), noise: 0.006,
                       pattern: { x, y in
                           let rib = 0.78 + 0.22 * cos(Double(x % 8) / 8 * 2 * .pi)
                           let row = 0.92 + 0.08 * cos(Double((y + (x / 4) % 2 * 3) % 6) / 6 * 2 * .pi)
                           let k = rib * row
                           return (0.62 * k, 0.58 * k, 0.52 * k)
                       }), name: "fabric-rib-knit")
    }

    /// Chunky knit: stitches about 12 × 10 px, dark between them.
    func testCreasesAreStraightenedOnChunkyKnit() throws {
        try run(Fabric(colour: (0.50, 0.12, 0.16), printColour: (0.92, 0.90, 0.86), noise: 0.006,
                       pattern: { x, y in
                           let shift = (y / 10) % 2 * 6
                           let u = Double((x + shift) % 12) / 12 - 0.5, v = Double(y % 10) / 10 - 0.5
                           let k = 0.5 + 0.5 * max(0, 1 - (u * u * 3.2 + v * v * 3.2))
                           return (0.50 * k, 0.12 * k, 0.16 * k)
                       }), name: "fabric-chunky-knit")
    }

    /// Tweed: uneven 3 px flecks of brightness, with specks of other colours.
    func testCreasesAreStraightenedOnTweed() throws {
        try run(Fabric(colour: (0.30, 0.32, 0.36), printColour: (0.92, 0.92, 0.90), noise: 0.004,
                       pattern: { x, y in
                           let k = 1 + 0.4 * self.noise(x / 3, y / 3 + 1000)
                           let speck = self.noise(x / 2 + 500, y / 2)
                           if speck > 0.46 { return (0.70 * k, 0.30 * k, 0.20 * k) }
                           if speck < -0.46 { return (0.55 * k, 0.60 * k, 0.65 * k) }
                           return (0.30 * k, 0.32 * k, 0.36 * k)
                       }), name: "fabric-tweed")
    }

    /// Corduroy: wales every 6 px with deep grooves.
    func testCreasesAreStraightenedOnCorduroy() throws {
        try run(Fabric(colour: (0.45, 0.30, 0.18), printColour: (0.92, 0.90, 0.86), noise: 0.006,
                       pattern: { x, _ in
                           let k = x % 6 == 0 ? 0.55 : (x % 6 == 1 || x % 6 == 5 ? 0.8 : 1.0)
                           return (0.45 * k, 0.30 * k, 0.18 * k)
                       }), name: "fabric-corduroy")
    }

    /// Leather, satin and PVC: folds bring narrow white highlights as well as shading.
    func testCreasesAreStraightenedOnBlackLeather() throws {
        try run(Fabric(colour: (0.08, 0.07, 0.065), printColour: (0.92, 0.92, 0.90), noise: 0.012, grain: 0.10,
                       gloss: Gloss(sheen: 0.006, specular: 0.07)), name: "fabric-black-leather")
    }

    func testCreasesAreStraightenedOnBrownLeather() throws {
        try run(Fabric(colour: (0.40, 0.22, 0.12), printColour: (0.95, 0.92, 0.85), noise: 0.006, grain: 0.10,
                       gloss: Gloss(sheen: 0.015, specular: 0.10)), name: "fabric-brown-leather")
    }

    func testCreasesAreStraightenedOnEmeraldSatin() throws {
        try run(Fabric(colour: (0.05, 0.42, 0.28), printColour: (0.04, 0.04, 0.05), noise: 0.004,
                       gloss: Gloss(sheen: 0.04, specular: 0.25)), name: "fabric-emerald-satin")
    }

    func testCreasesAreStraightenedOnBlackPVC() throws {
        try run(Fabric(colour: (0.04, 0.04, 0.045), printColour: (0.95, 0.95, 0.95), noise: 0.006,
                       gloss: Gloss(sheen: 0.003, specular: 1.6, valley: 0.30, ridge: 0.35)), name: "fabric-black-pvc")
    }

    /// White text and the logo under a crease highlight: only print safety is asserted.
    func testWhiteTextUnderCreaseHighlightOnBlackLeather() throws {
        try run(Fabric(colour: (0.08, 0.07, 0.065), printColour: (0.92, 0.92, 0.90), noise: 0.012, grain: 0.10,
                       gloss: Gloss(sheen: 0.006, specular: 0.07),
                       extraCreases: [Crease(angle: 2.207, offset: 101, width: 10, depth: 0.10)], checkCreases: false),
                name: "fabric-black-leather-print-highlight")
    }

    /// Velvet: deep pile colour, fine pile mottling, and folds that light up on
    /// their flanks in the cloth's own colour as well as shading.
    func testCreasesAreStraightenedOnBurgundyVelvet() throws {
        try run(Fabric(colour: (0.34, 0.05, 0.10), printColour: (0.92, 0.85, 0.60), noise: 0.006,
                       pattern: { x, y in
                           let k = 1 + 0.10 * self.noise(x / 3, y / 3 + 3000) + 0.05 * self.noise(x, y + 4000)
                           return (0.34 * k, 0.05 * k, 0.10 * k)
                       }, velvet: Velvet(rim: 0.9, whiteRim: 0.004)), name: "fabric-burgundy-velvet")
    }

    func testCreasesAreStraightenedOnBlackVelvet() throws {
        try run(Fabric(colour: (0.05, 0.05, 0.06), printColour: (0.92, 0.92, 0.90), noise: 0.010,
                       pattern: { x, y in
                           let k = 1 + 0.12 * self.noise(x / 3, y / 3 + 3000)
                           return (0.05 * k, 0.05 * k, 0.06 * k)
                       }, velvet: Velvet(rim: 1.4, whiteRim: 0.003)), name: "fabric-black-velvet")
    }

    /// Fur: long strands (2 px across, about 20 px along, leaning) with dark
    /// gaps between clumps. Thick fur folds broadly (twice as wide), and is
    /// straightened with the Fold Size raised to match.
    func furStrands(_ x: Int, _ y: Int) -> Double {
        let lean = y / 4
        let strand = self.noise((x + lean) / 2, (y + ((x + lean) / 2) * 7) / 20 + 5000)
        let clump = self.noise((x + lean) / 6, y / 36 + 6000)
        return max(0.25, 1 + 0.55 * strand + 0.35 * clump)
    }

    func testCreasesAreStraightenedOnBrownFur() throws {
        try run(Fabric(colour: (0.42, 0.28, 0.16), printColour: (0.95, 0.93, 0.88), noise: 0.004,
                       pattern: { x, y in
                           let k = self.furStrands(x, y)
                           return (0.42 * k, 0.28 * k, 0.16 * k)
                       }, foldWidth: 2, foldSize: 0.8), name: "fabric-brown-fur")
    }

    func testCreasesAreStraightenedOnWhiteFauxFur() throws {
        try run(Fabric(colour: (0.80, 0.78, 0.74), printColour: (0.10, 0.10, 0.12), noise: 0.004,
                       pattern: { x, y in
                           let k = min(1.2, 0.35 + 0.65 * self.furStrands(x, y))
                           return (0.80 * k, 0.78 * k, 0.74 * k)
                       }, foldWidth: 2, foldSize: 0.8), name: "fabric-white-fur")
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

        let shares = engine.glossShares(input, mask: mask, scale: 1)
        print(String(format: "[%@] gloss evidence: candidate %.4f seed %.4f line %.4f", name, shares.candidate, shares.seed, shares.line))
        if fabric.gloss != nil { XCTAssertGreaterThan(shares.line, 0.005, "shiny mode would stay off") }

        let started = Date()
        let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let result = engine.straightenFabric(input, mask: mask, amount: 1, foldSize: fabric.foldSize, scale: 1) { label, map in
            if let picture = engine.context.createCGImage(map.cropped(to: input.extent), from: input.extent,
                                                          format: .RGBA8, colorSpace: sRGBSpace) {
                self.save(picture, name + "-debug-" + label)
            }
        }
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
        var logoBefore: [Double] = [], logoAfter: [Double] = [], textBefore: [Double] = [], textAfter: [Double] = []
        var outsideChange: [Double] = []
        var flatAfter: [Double] = []   // texture where there is no crease
        var sumAfter = (0.0, 0.0, 0.0), sumTruth = (0.0, 0.0, 0.0)
        var parts = [(0.0, 0.0), (0.0, 0.0), (0.0, 0.0)]   // shadow, sheen only, raised
        var signed = [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
        for y in 0..<n {
            for x in 0..<n - 1 {
                let i = y * n + x
                if inside(garment, x, y, inset: 12), !inside(logo.insetBy(dx: -12, dy: -12), x, y),
                   !inside(text.insetBy(dx: -12, dy: -12), x, y),
                   fabric.second == nil || abs(x - Int(garment.midX)) > 8 {
                    let shade = abs(shading(fabric, x, y) - 1), shine = specular(fabric, x, y)
                    let rim = pileRim(fabric, x, y) * (fabric.velvet?.rim ?? 0)
                    if shade > 0.05 || shine > 0.004 || rim > 0.05 {
                        creaseBefore.append(err(before, truth, i)); creaseAfter.append(err(after, truth, i))
                        let part = rim > 0.05 && shade < 0.05 ? 1 : (shading(fabric, x, y) < 1 ? 0 : 2)
                        parts[part].0 += err(after, truth, i); parts[part].1 += 1
                        for ch in 0..<3 { signed[part][ch] += Double(after[i * 4 + ch]) - Double(truth[i * 4 + ch]) }
                    } else if shade < 0.01 && shine < 0.0005 && rim < 0.01 {
                        flatAfter.append(err(after, truth, i))
                    }
                    weaveAfter += abs(Double(after[i * 4 + 2]) - Double(after[(i + 1) * 4 + 2]))
                    weaveTruth += abs(Double(truth[i * 4 + 2]) - Double(truth[(i + 1) * 4 + 2]))
                    sumAfter.0 += Double(after[i * 4]); sumAfter.1 += Double(after[i * 4 + 1]); sumAfter.2 += Double(after[i * 4 + 2])
                    sumTruth.0 += Double(truth[i * 4]); sumTruth.1 += Double(truth[i * 4 + 1]); sumTruth.2 += Double(truth[i * 4 + 2])
                }
                if inside(logo, x, y, inset: 2) { logoBefore.append(err(before, truth, i)); logoAfter.append(err(after, truth, i)) }
                if inside(text, x, y, inset: 2) { textBefore.append(err(before, truth, i)); textAfter.append(err(after, truth, i)) }
                if !inside(garment.insetBy(dx: -4, dy: -4), x, y) { outsideChange.append(err(after, before, i)) }
            }
        }
        let colourShift = abs(sumAfter.2 / max(sumAfter.0 + sumAfter.1 + sumAfter.2, 1)
                              - sumTruth.2 / max(sumTruth.0 + sumTruth.1 + sumTruth.2, 1))
        let brightnessShift = abs((sumAfter.0 + sumAfter.1 + sumAfter.2) / max(sumTruth.0 + sumTruth.1 + sumTruth.2, 1) - 1)
        func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(max(v.count, 1)) }
        func p95(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[Int(Double(v.count - 1) * 0.95)] }
        let summary = String(format: "[%@] %.2fs. crease pixels %d: error vs pressed before mean %.4f p95 %.4f, after mean %.4f p95 %.4f; weave kept %.2f; uncreased error %.4f; logo error %.4f → %.4f; text error %.4f → %.4f; outside max %.4f; colour shift %.4f; brightness shift %.3f",
                             name, elapsed, creaseBefore.count, mean(creaseBefore), p95(creaseBefore), mean(creaseAfter), p95(creaseAfter),
                             weaveAfter / max(weaveTruth, 1), mean(flatAfter), mean(logoBefore), mean(logoAfter), mean(textBefore), mean(textAfter),
                             outsideChange.max() ?? 0, colourShift, brightnessShift)
        print(summary)
        print(String(format: "[%@] crease error by part: shadow %.4f (%d px, rgb %+.1f %+.1f %+.1f), sheen only %.4f (%d px, rgb %+.1f %+.1f %+.1f), raised %.4f (%d px, rgb %+.1f %+.1f %+.1f)",
                     name, parts[0].0 / max(parts[0].1, 1), Int(parts[0].1), signed[0][0] / max(parts[0].1, 1), signed[0][1] / max(parts[0].1, 1), signed[0][2] / max(parts[0].1, 1),
                     parts[1].0 / max(parts[1].1, 1), Int(parts[1].1), signed[1][0] / max(parts[1].1, 1), signed[1][1] / max(parts[1].1, 1), signed[1][2] / max(parts[1].1, 1),
                     parts[2].0 / max(parts[2].1, 1), Int(parts[2].1), signed[2][0] / max(parts[2].1, 1), signed[2][1] / max(parts[2].1, 1), signed[2][2] / max(parts[2].1, 1)))

        if fabric.checkCreases {
            XCTAssertLessThan(mean(creaseAfter), mean(creaseBefore) * 0.3, summary)
            XCTAssertLessThan(p95(creaseAfter), p95(creaseBefore) * 0.4, summary)
        }
        XCTAssertGreaterThan(weaveAfter / max(weaveTruth, 1), 0.8, summary)
        XCTAssertLessThan(weaveAfter / max(weaveTruth, 1), 1.25, summary)
        // Texture (knit, tweed, ribs) is kept where there was nothing to straighten.
        XCTAssertLessThan(mean(flatAfter), 0.02, summary)
        // Prints are never made worse (a large one may simply be left as it is).
        XCTAssertLessThan(mean(logoAfter), mean(logoBefore) + 0.01, summary)
        XCTAssertLessThan(mean(textAfter), mean(textBefore) + 0.01, summary)
        XCTAssertLessThanOrEqual(outsideChange.max() ?? 0, 2.0 / 255, summary)
        XCTAssertLessThan(colourShift, 0.01, summary)
        XCTAssertLessThan(brightnessShift, 0.06, summary)
    }
}
#endif
