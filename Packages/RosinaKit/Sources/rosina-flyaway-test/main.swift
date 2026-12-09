// Tries Rosina's flyaway removal on your own photographs and saves
// before / after / detected images for review. Nothing is changed in the
// photographs themselves, and nothing is sent anywhere.
//
//   swift run -c release --package-path Packages/RosinaKit rosina-flyaway-test PHOTO [PHOTO ...]
//
// Results go to "Rosina Flyaway Test" on the Desktop (or the folder given
// with --out FOLDER).
#if canImport(CoreImage) && canImport(Vision) && canImport(ImageIO)
import Foundation
import CoreImage
import ImageIO
import Vision
import RosinaDevelop
import RosinaRender

setenv("ROSINA_FLYAWAY", "1", 1)

var arguments = Array(CommandLine.arguments.dropFirst())
var output = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Desktop").appendingPathComponent("Rosina Flyaway Test")
if let index = arguments.firstIndex(of: "--out"), index + 1 < arguments.count {
    output = URL(fileURLWithPath: (arguments[index + 1] as NSString).expandingTildeInPath)
    arguments.removeSubrange(index...index + 1)
}
guard !arguments.isEmpty else {
    print("Usage: rosina-flyaway-test PHOTO [PHOTO ...] [--out FOLDER]")
    exit(1)
}

let rawExtensions: Set<String> = ["cr3", "cr2", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef",
                                  "dng", "3fr", "iiq", "x3f", "srw", "mos", "erf", "kdc", "mrw", "rwl"]
let engine = RenderEngine()
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func save(_ image: CGImage, _ url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
    CGImageDestinationFinalize(destination)
}

/// Squares around each head, in CGImage (top-left) coordinates.
func headAreas(in image: CGImage) -> [CGRect] {
    let request = VNDetectFaceRectanglesRequest()
    try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    let w = CGFloat(image.width), h = CGFloat(image.height)
    return (request.results ?? []).map { face in
        let box = face.boundingBox
        let side = max(box.width * w, box.height * h) * 2.8
        let centre = CGPoint(x: box.midX * w, y: (1 - box.maxY + box.height * 0.35) * h)
        return CGRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
    }
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for path in arguments {
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    let name = url.deletingPathExtension().lastPathComponent
    print("\(url.lastPathComponent):")
    let source: CIImage
    do {
        source = try engine.loadSource(url: url, isRaw: rawExtensions.contains(url.pathExtension.lowercased()), maxDimension: nil)
    } catch {
        print("  could not open: \(error.localizedDescription)")
        continue
    }
    let key = url.path
    var renders: [(String, CGImage)] = []
    guard let before = engine.renderCGImage(source: source, settings: EditSettings(), cacheKey: key) else {
        print("  could not render"); continue
    }
    renders.append(("1-before", before))
    for strength in [50.0, 100.0] {
        var settings = EditSettings()
        settings.retouch[.flyawayRemoval] = strength
        let started = Date()
        if let after = engine.renderCGImage(source: source, settings: settings, cacheKey: key) {
            renders.append(("2-after-\(Int(strength))", after))
        }
        print(String(format: "  strength %.0f: %.1f s", strength, Date().timeIntervalSince(started)))
        var options = RenderOptions()
        options.retouchOverlay = .hairBand
        if let detected = engine.renderCGImage(source: source, settings: settings, options: options, cacheKey: key) {
            renders.append(("3-detected-\(Int(strength))", detected))
        }
    }
    let heads = headAreas(in: before)
    if heads.isEmpty { print("  no face found: flyaway removal only works around a detected head") }
    for (label, image) in renders {
        save(image, output.appendingPathComponent("\(name)-\(label).jpg"))
        for (index, area) in heads.enumerated() {
            if let crop = image.cropping(to: area) {
                save(crop, output.appendingPathComponent("\(name)-head\(index + 1)-\(label).jpg"))
            }
        }
    }
    print("  saved to \(output.path)")
}
#else
print("rosina-flyaway-test needs macOS.")
#endif
