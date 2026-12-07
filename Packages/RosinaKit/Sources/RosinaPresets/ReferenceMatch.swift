import Foundation
import RosinaDevelop

/// Tonal and colour characteristics of an image.
public struct ImageStatistics: Equatable, Sendable {
    /// Mean brightness, 0...1 (display-encoded).
    public var meanLuma: Double
    /// Spread of brightness: a measure of contrast.
    public var lumaDeviation: Double
    /// Brightness of the darkest and brightest 5%.
    public var blackPoint: Double
    public var whitePoint: Double
    public var meanSaturation: Double
    /// Mean colour overall, and of the darkest and brightest thirds.
    public var mean: RGB
    public var shadows: RGB
    public var highlights: RGB

    /// Measures an image supplied as 8-bit sRGB RGBA (or RGBX) pixels.
    public init?(rgba: [UInt8], pixelCount: Int) {
        guard pixelCount > 0, rgba.count >= pixelCount * 4 else { return nil }
        var lumas = [Double](repeating: 0, count: pixelCount)
        var sum = (r: 0.0, g: 0.0, b: 0.0), saturation = 0.0
        for index in 0..<pixelCount {
            let r = Double(rgba[index * 4]) / 255, g = Double(rgba[index * 4 + 1]) / 255, b = Double(rgba[index * 4 + 2]) / 255
            lumas[index] = 0.2126 * r + 0.7152 * g + 0.0722 * b
            sum.r += r; sum.g += g; sum.b += b
            let high = max(r, g, b), low = min(r, g, b)
            saturation += high > 0.001 ? (high - low) / high : 0
        }
        let count = Double(pixelCount)
        let meanValue = lumas.reduce(0, +) / count
        let sorted = lumas.sorted()
        let lowCut = sorted[min(pixelCount - 1, pixelCount / 3)]
        let highCut = sorted[min(pixelCount - 1, pixelCount * 2 / 3)]
        var dark = (r: 0.0, g: 0.0, b: 0.0, n: 0.0), bright = (r: 0.0, g: 0.0, b: 0.0, n: 0.0)
        for index in 0..<pixelCount {
            let r = Double(rgba[index * 4]) / 255, g = Double(rgba[index * 4 + 1]) / 255, b = Double(rgba[index * 4 + 2]) / 255
            if lumas[index] <= lowCut { dark.r += r; dark.g += g; dark.b += b; dark.n += 1 }
            if lumas[index] >= highCut { bright.r += r; bright.g += g; bright.b += b; bright.n += 1 }
        }
        meanLuma = meanValue
        lumaDeviation = (lumas.reduce(0) { $0 + ($1 - meanValue) * ($1 - meanValue) } / count).squareRoot()
        blackPoint = sorted[min(pixelCount - 1, pixelCount / 20)]
        whitePoint = sorted[min(pixelCount - 1, pixelCount * 19 / 20)]
        meanSaturation = saturation / count
        mean = RGB(Float(sum.r / count), Float(sum.g / count), Float(sum.b / count))
        shadows = RGB(Float(dark.r / max(dark.n, 1)), Float(dark.g / max(dark.n, 1)), Float(dark.b / max(dark.n, 1)))
        highlights = RGB(Float(bright.r / max(bright.n, 1)), Float(bright.g / max(bright.n, 1)),
                         Float(bright.b / max(bright.n, 1)))
    }
}

/// Proposes an editing recipe that moves a photograph's overall tone and
/// colour towards a reference photograph's.
///
/// This compares global statistics. It matches brightness, contrast, colour
/// balance, saturation and shadow/highlight tint; it cannot reproduce local
/// edits, lighting or a specific film stock.
public enum ReferenceMatch {
    public struct Recipe: Sendable {
        public var content: PresetContent
        /// Plain-language reasons, one per adjustment proposed.
        public var explanation: [String]
    }

    private static func clamp(_ value: Double, _ limit: Double) -> Double { min(max(value, -limit), limit) }

    private static func hueAndChroma(_ color: RGB) -> (hue: Double, chroma: Double) {
        let r = Double(color.r), g = Double(color.g), b = Double(color.b)
        let high = max(r, g, b), low = min(r, g, b), chroma = high - low
        guard chroma > 1e-6 else { return (0, 0) }
        var hue: Double
        if high == r { hue = ((g - b) / chroma).truncatingRemainder(dividingBy: 6) }
        else if high == g { hue = (b - r) / chroma + 2 }
        else { hue = (r - g) / chroma + 4 }
        hue *= 60
        if hue < 0 { hue += 360 }
        return (hue, chroma)
    }

    public static func recipe(reference: ImageStatistics, target: ImageStatistics) -> Recipe {
        var values: [AdjustmentID: Double] = [:]
        var reasons: [String] = []
        func propose(_ id: AdjustmentID, _ value: Double, threshold: Double, _ reason: String) {
            guard abs(value) >= threshold else { return }
            values[id] = (value * 100).rounded() / 100
            reasons.append(reason)
        }

        // Brightness, compared in linear light and expressed in stops.
        let stops = clamp(log2(pow(max(reference.meanLuma, 0.01), 2.2) / pow(max(target.meanLuma, 0.01), 2.2)), 2)
        propose(.exposure, stops, threshold: 0.08,
                stops > 0 ? "The reference is brighter overall." : "The reference is darker overall.")

        let contrast = clamp((reference.lumaDeviation / max(target.lumaDeviation, 0.01) - 1) * 80, 60)
        propose(.contrast, contrast.rounded(), threshold: 4,
                contrast > 0 ? "The reference has more contrast." : "The reference is flatter.")

        let blacks = clamp((reference.blackPoint - target.blackPoint) * 250, 50)
        propose(.blacks, blacks.rounded(), threshold: 4,
                blacks > 0 ? "The reference has lifted, softer blacks." : "The reference has deeper blacks.")
        let whites = clamp((reference.whitePoint - target.whitePoint) * 250, 50)
        propose(.whites, whites.rounded(), threshold: 4,
                whites > 0 ? "The reference has brighter whites." : "The reference holds its whites back.")

        let saturation = clamp((reference.meanSaturation / max(target.meanSaturation, 0.02) - 1) * 80, 60)
        propose(.saturation, saturation.rounded(), threshold: 4,
                saturation > 0 ? "The reference is more colourful." : "The reference is more muted.")

        // Colour balance: red against blue is warmth; green against both is tint.
        func warmth(_ s: ImageStatistics) -> Double { Double(s.mean.r - s.mean.b) }
        func green(_ s: ImageStatistics) -> Double { Double(s.mean.g) - Double(s.mean.r + s.mean.b) / 2 }
        let temperature = clamp((warmth(reference) - warmth(target)) * 300, 60)
        propose(.temperature, temperature.rounded(), threshold: 4,
                temperature > 0 ? "The reference is warmer." : "The reference is cooler.")
        let tint = clamp(-(green(reference) - green(target)) * 300, 50)
        propose(.tint, tint.rounded(), threshold: 4,
                tint > 0 ? "The reference leans magenta." : "The reference leans green.")

        // A tint that the reference has in its shadows or highlights, beyond
        // any overall colour balance (already handled by temperature and tint)
        // and beyond what the photograph already has, becomes colour grading.
        func cast(_ color: RGB) -> (Double, Double, Double) {
            // Relative to brightness, so an overall cast (which scales with
            // brightness) reads the same in dark and bright areas.
            let mean = Double(color.r + color.g + color.b) / 3
            let scale = max(mean, 0.05)
            return ((Double(color.r) - mean) / scale, (Double(color.g) - mean) / scale, (Double(color.b) - mean) / scale)
        }
        let overall = (cast(reference.mean), cast(target.mean))
        for (zone, from, to, label) in [(GradingZone.shadows, reference.shadows, target.shadows, "shadows"),
                                        (.highlights, reference.highlights, target.highlights, "highlights")] {
            let a = cast(from), b = cast(to)
            let delta = RGB(Float(0.5 + (a.0 - b.0) - (overall.0.0 - overall.1.0)),
                            Float(0.5 + (a.1 - b.1) - (overall.0.1 - overall.1.1)),
                            Float(0.5 + (a.2 - b.2) - (overall.0.2 - overall.1.2)))
            let (hue, chroma) = hueAndChroma(delta)
            let amount = min((chroma * 60).rounded(), 40)
            if amount >= 6 {
                values[.gradingHue(zone)] = hue.rounded()
                values[.gradingSaturation(zone)] = amount
                reasons.append("The reference's \(label) carry a colour tint.")
            }
        }

        let stored = Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
        return Recipe(content: PresetContent(values: stored), explanation: reasons)
    }
}

#if canImport(ImageIO)
import ImageIO
import CoreGraphics

public extension ImageStatistics {
    /// Decodes a small sRGB copy of an image file and measures it. The file is only read.
    static func measure(url: URL) -> ImageStatistics? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? ImageStatistics(rgba: pixels, pixelCount: width * height) : nil
    }
}
#endif
