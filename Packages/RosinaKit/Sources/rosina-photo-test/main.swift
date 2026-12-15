// Runs every Rosina tool on your own photographs and saves the results for
// review, with a summary and an index page. Photographs are only read: nothing
// is changed in them, and nothing is sent anywhere.
//
//   swift run -c release --package-path Packages/RosinaKit rosina-photo-test PHOTO [PHOTO ...] [--out FOLDER]
//
// Results go to "Rosina Photo Test" on the Desktop unless --out is given.
#if canImport(CoreImage) && canImport(Vision) && canImport(ImageIO)
import Foundation
import CoreImage
import ImageIO
import RosinaDevelop
import RosinaRender
import RosinaPresets
import RosinaCulling

var arguments = Array(CommandLine.arguments.dropFirst())
var output = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Desktop").appendingPathComponent("Rosina Photo Test")
if let index = arguments.firstIndex(of: "--out"), index + 1 < arguments.count {
    output = URL(fileURLWithPath: (arguments[index + 1] as NSString).expandingTildeInPath)
    arguments.removeSubrange(index...index + 1)
}
var only: String?
if let index = arguments.firstIndex(of: "--only"), index + 1 < arguments.count {
    only = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
}
guard !arguments.isEmpty else { print("Usage: rosina-photo-test PHOTO [PHOTO ...] [--out FOLDER]"); exit(1) }

let rawExtensions: Set<String> = ["cr3", "cr2", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef",
                                  "dng", "3fr", "iiq", "x3f", "srw", "mos", "erf", "kdc", "mrw", "rwl"]
let engine = RenderEngine()

struct Feature {
    var group: String
    var name: String
    var apply: (inout EditSettings) -> Void
}

func adjust(_ group: String, _ name: String, _ values: [(AdjustmentID, Double)]) -> Feature {
    Feature(group: group, name: name) { s in for (id, v) in values { s[id] = v } }
}
func retouch(_ name: String, _ id: RetouchID, _ value: Double = 100, extra: [(RetouchID, Double)] = []) -> Feature {
    Feature(group: "Retouch", name: name) { s in s.retouch[id] = value; for (e, v) in extra { s.retouch[e] = v } }
}

var features: [Feature] = [
    adjust("Basic", "Exposure +1", [(.exposure, 1)]),
    adjust("Basic", "Exposure -1", [(.exposure, -1)]),
    adjust("Basic", "Contrast +50", [(.contrast, 50)]),
    adjust("Basic", "Highlights -100 Shadows +100", [(.highlights, -100), (.shadows, 100)]),
    adjust("Basic", "Whites +50 Blacks -50", [(.whites, 50), (.blacks, -50)]),
    adjust("Basic", "Warmer", [(.temperature, 40), (.tint, 10)]),
    adjust("Basic", "Cooler", [(.temperature, -40)]),
    adjust("Basic", "Vibrance +60", [(.vibrance, 60)]),
    adjust("Basic", "Saturation -100", [(.saturation, -100)]),
    adjust("Presence", "Texture +60", [(.texture, 60)]),
    adjust("Presence", "Clarity +60", [(.clarity, 60)]),
    adjust("Presence", "Dehaze +50", [(.dehaze, 50)]),
    adjust("Detail", "Sharpening 80", [(.sharpening, 80)]),
    adjust("Detail", "Noise Reduction 60", [(.noiseReduction, 60)]),
    adjust("Effects", "Grain 50", [(.grain, 50)]),
    adjust("Effects", "Vignette -60", [(.vignette, -60)]),
    adjust("HSL", "Orange luminance +40", [(.hsl(.orange, .luminance), 40)]),
    adjust("HSL", "Red saturation -50", [(.hsl(.red, .saturation), -50)]),
    adjust("Colour Grading", "Teal shadows, warm highlights",
           [(.gradingHue(.shadows), 200), (.gradingSaturation(.shadows), 30),
            (.gradingHue(.highlights), 40), (.gradingSaturation(.highlights), 25)]),
    adjust("Geometry", "Straighten 5°", [(.straighten, 5)]),
    adjust("Lens", "Lens distortion +30", [(.lensDistortion, 30)]),
    Feature(group: "Tone Curve", name: "S-curve") { s in
        s.curves.master = [CurvePoint(x: 0, y: 0), CurvePoint(x: 0.25, y: 0.18), CurvePoint(x: 0.75, y: 0.84), CurvePoint(x: 1, y: 1)]
    },
    Feature(group: "Crop", name: "Crop and rotate") { s in
        s.crop = CropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8); s.quarterTurns = 1
    },
    retouch("Skin Smoothing", .skinSmoothing),
    retouch("Blemish Removal", .blemishRemoval),
    retouch("Under-Eye", .underEye),
    retouch("Shine Reduction", .shineReduction),
    retouch("Eye Enhancement", .eyeEnhancement),
    retouch("Teeth Whitening", .teethWhitening),
    retouch("Lip Enhancement", .lipEnhancement),
    retouch("Skin Tone", .skinTone),
    retouch("Facial Detail", .faceDetail),
    retouch("Flyaway Removal", .flyawayRemoval),
    retouch("Eyebrow Strays", .eyebrowStrays),
    retouch("Fine Facial Hair", .facialHair),
    retouch("Wrinkle Straightening", .wrinkleReduction),
    retouch("Dust Removal", .dustRemoval),
    retouch("Background Blur", .backgroundBlur),
    retouch("Subject Light +60", .subjectLight, 60),
    Feature(group: "Retouch", name: "Background white") { s in
        s.retouch.background.kind = .color; s.retouch.background.red = 1; s.retouch.background.green = 1; s.retouch.background.blue = 1
    },
]
for profile in ColorProfile.allCases where profile != .standard {
    features.append(Feature(group: "Profile", name: profile.displayName) { s in s.profile = profile })
}
for preset in BuiltInPresets.all {
    features.append(Feature(group: "Preset", name: preset.name) { s in preset.apply(to: &s) })
}

/// Mean colour and luminance spread of a small copy, and its difference from another.
struct Stats { var pixels: [Float]; var mean: Double; var clippedBlack: Double; var clippedWhite: Double }
func stats(_ image: CGImage) -> Stats {
    let side = 768
    var bytes = [UInt8](repeating: 0, count: side * side * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let ctx = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    }
    var pixels: [Float] = [], sum = 0.0, black = 0, white = 0
    for i in stride(from: 0, to: bytes.count, by: 4) {
        let l = (0.2126 * Double(bytes[i]) + 0.7152 * Double(bytes[i + 1]) + 0.0722 * Double(bytes[i + 2])) / 255
        pixels.append(Float(bytes[i])); pixels.append(Float(bytes[i + 1])); pixels.append(Float(bytes[i + 2]))
        sum += l
        if max(bytes[i], bytes[i + 1], bytes[i + 2]) <= 2 { black += 1 }
        if min(bytes[i], bytes[i + 1], bytes[i + 2]) >= 253 { white += 1 }
    }
    let n = Double(side * side)
    return Stats(pixels: pixels, mean: sum / n, clippedBlack: Double(black) / n, clippedWhite: Double(white) / n)
}
func change(_ a: Stats, _ b: Stats) -> Double {
    guard a.pixels.count == b.pixels.count else { return -1 }
    var total = 0.0
    for i in 0..<a.pixels.count { total += Double(abs(a.pixels[i] - b.pixels[i])) }
    return total / Double(a.pixels.count) / 255
}
/// Share of pixels whose colour moved by more than 3 levels.
func touched(_ a: Stats, _ b: Stats) -> Double {
    guard a.pixels.count == b.pixels.count else { return -1 }
    var count = 0
    for i in stride(from: 0, to: a.pixels.count, by: 3) {
        if abs(a.pixels[i] - b.pixels[i]) > 3 || abs(a.pixels[i + 1] - b.pixels[i + 1]) > 3 || abs(a.pixels[i + 2] - b.pixels[i + 2]) > 3 { count += 1 }
    }
    return Double(count) / Double(a.pixels.count / 3)
}

/// The photograph dimmed, with changed pixels in red; and the box around the
/// densest changes (for a zoomed crop), in the photograph's pixels.
func changeMap(_ a: Stats, _ b: Stats, before: CGImage) -> (image: CGImage, box: CGRect)? {
    let side = 768
    guard a.pixels.count == side * side * 3, b.pixels.count == a.pixels.count else { return nil }
    var bytes = [UInt8](repeating: 255, count: side * side * 4)
    var hits: [(Int, Int)] = []
    for y in 0..<side {
        for x in 0..<side {
            let i = (y * side + x) * 3, o = (y * side + x) * 4
            let d = max(abs(a.pixels[i] - b.pixels[i]), abs(a.pixels[i + 1] - b.pixels[i + 1]), abs(a.pixels[i + 2] - b.pixels[i + 2]))
            let grey = UInt8((a.pixels[i] * 0.2 + a.pixels[i + 1] * 0.6 + a.pixels[i + 2] * 0.2) * 0.45)
            if d > 3 {
                bytes[o] = 255; bytes[o + 1] = 30; bytes[o + 2] = 30
                hits.append((x, y))
            } else {
                bytes[o] = grey; bytes[o + 1] = grey; bytes[o + 2] = grey
            }
        }
    }
    guard !hits.isEmpty else { return nil }
    // Densest 128-pixel window (of the 768 map), searched on a coarse grid.
    var best = (0, 0, -1)
    for gy in stride(from: 0, through: side - 128, by: 32) {
        for gx in stride(from: 0, through: side - 128, by: 32) {
            let c = hits.reduce(0) { $0 + ($1.0 >= gx && $1.0 < gx + 128 && $1.1 >= gy && $1.1 < gy + 128 ? 1 : 0) }
            if c > best.2 { best = (gx, gy, c) }
        }
    }
    let sx = CGFloat(before.width) / CGFloat(side), sy = CGFloat(before.height) / CGFloat(side)
    // Stats rows are top-down (CGContext draws with the origin at the bottom, the buffer starts at the top).
    let box = CGRect(x: CGFloat(best.0) * sx, y: CGFloat(best.1) * sy, width: 128 * sx, height: 128 * sy).integral
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    guard let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
    return (image, box)
}

func save(_ image: CGImage, _ url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
    CGImageDestinationFinalize(destination)
}
func slug(_ s: String) -> String {
    s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") { $0.append($1) }
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var html = "<!doctype html><meta charset=utf-8><title>Rosina photo test</title><style>body{font:14px -apple-system;background:#1b1b1b;color:#ddd;margin:20px}img{width:420px;margin:4px;vertical-align:top}figure{display:inline-block;margin:6px}figcaption{font-size:12px;color:#aaa}.warn{color:#f88}</style>"
var problems: [String] = []
let analyzer = CullingAnalyzer()

for path in arguments {
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    let name = url.deletingPathExtension().lastPathComponent
    print("\n\(url.lastPathComponent)")
    html += "<h2>\(url.lastPathComponent)</h2>"
    if let analysis = analyzer.analyze(url: url) {
        let score = Scoring.score(analysis, weights: CullingWeights())
        let flags = score.flags
        let line = String(format: "  Culling: score %.0f, sharpness %.0f, exposure %.0f, composition %.0f; flags %@",
                          score.total, score.sharpness * 100, score.exposure * 100, score.composition * 100,
                          flags.isEmpty ? "none" : flags.map { "\($0)" }.joined(separator: ", "))
        print(line); html += "<p>\(line)</p>"
    } else { print("  Culling: could not analyse"); problems.append("\(name): culling could not analyse") }

    let folder = output.appendingPathComponent(name)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let source: CIImage
    let loadStart = Date()
    do {
        source = try engine.loadSource(url: url, isRaw: rawExtensions.contains(url.pathExtension.lowercased()), maxDimension: 3000)
    } catch {
        print("  could not open: \(error.localizedDescription)"); problems.append("\(name): could not open"); continue
    }
    print(String(format: "  opened in %.1f s (%.0f × %.0f)", Date().timeIntervalSince(loadStart), source.extent.width, source.extent.height))
    let key = url.path
    guard let before = engine.renderCGImage(source: source, settings: EditSettings(), cacheKey: key) else {
        print("  could not render"); problems.append("\(name): could not render"); continue
    }
    save(before, folder.appendingPathComponent("00-before.jpg"))
    html += "<figure><img src='\(name)/00-before.jpg'><figcaption>Before</figcaption></figure>"
    let base = stats(before)
    for (index, feature) in features.enumerated() {
        if let only, feature.group != only { continue }
        var settings = EditSettings()
        feature.apply(&settings)
        let started = Date()
        guard let after = engine.renderCGImage(source: source, settings: settings, cacheKey: key) else {
            print("  ✗ \(feature.group) / \(feature.name): render failed"); problems.append("\(name): \(feature.name) render failed")
            continue
        }
        let seconds = Date().timeIntervalSince(started)
        let s = stats(after)
        let delta = feature.name == "Crop and rotate" || feature.name == "Straighten 5°" || feature.name == "Lens distortion +30"
            ? -1 : change(base, s)
        var notes: [String] = []
        let area = delta < 0 ? -1 : touched(base, s)
        if area >= 0 && area < 0.0002 { notes.append("no visible change") }
        if s.clippedBlack > base.clippedBlack + 0.2 { notes.append("lost to black") }
        if s.clippedWhite > base.clippedWhite + 0.2 && feature.name != "Background white" { notes.append("blown to white") }
        if seconds > 15 { notes.append("slow") }
        let file = String(format: "%02d-%@.jpg", index + 1, slug(feature.group + " " + feature.name))
        if feature.group == "Retouch", area > 0, let map = changeMap(base, s, before: before) {
            save(map.image, folder.appendingPathComponent(file.replacingOccurrences(of: ".jpg", with: "-changes.jpg")))
            if let a = before.cropping(to: map.box), let b = after.cropping(to: map.box) {
                save(a, folder.appendingPathComponent(file.replacingOccurrences(of: ".jpg", with: "-zoom-before.jpg")))
                save(b, folder.appendingPathComponent(file.replacingOccurrences(of: ".jpg", with: "-zoom-after.jpg")))
            }
            print(String(format: "      changes around x %.0f–%.0f, y %.0f–%.0f (of %d × %d)",
                         map.box.minX, map.box.maxX, map.box.minY, map.box.maxY, before.width, before.height))
        }
        save(after, folder.appendingPathComponent(file))
        let line = String(format: "  %@ %@ / %@: %.1f s, change %@%@", notes.isEmpty ? "✓" : "!", feature.group, feature.name, seconds,
                          delta < 0 ? "n/a" : String(format: "%.4f, pixels touched %.3f%%", delta, area * 100), notes.isEmpty ? "" : " — " + notes.joined(separator: ", "))
        print(line)
        if !notes.isEmpty { problems.append("\(name): \(feature.name): \(notes.joined(separator: ", "))") }
        html += "<figure><img src='\(name)/\(file)'><figcaption\(notes.isEmpty ? "" : " class=warn")>\(feature.group) / \(feature.name)\(notes.isEmpty ? "" : " — " + notes.joined(separator: ", "))</figcaption></figure>"
    }
}
try? html.write(to: output.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
print("\nProblems flagged: \(problems.count)")
for p in problems { print("  - \(p)") }
print("Results: \(output.path)/index.html")
#else
print("rosina-photo-test needs macOS.")
#endif
