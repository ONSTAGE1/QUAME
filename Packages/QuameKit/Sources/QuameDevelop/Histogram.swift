import Foundation

/// Red, green, blue and luminance histograms of an image, 256 bins each.
public struct Histogram: Equatable, Sendable {
    public static let binCount = 256

    public var red: [Int]
    public var green: [Int]
    public var blue: [Int]
    public var luminance: [Int]
    public var pixelCount: Int
    /// Fraction of pixels with every channel at or near black.
    public var clippedShadows: Double
    /// Fraction of pixels with any channel at or near white.
    public var clippedHighlights: Double

    /// Measures 8-bit RGBA (or RGBX) pixels; alpha is ignored.
    public init?(rgba: [UInt8], pixelCount: Int) {
        guard pixelCount > 0, rgba.count >= pixelCount * 4 else { return nil }
        var r = [Int](repeating: 0, count: Self.binCount), g = r, b = r, y = r
        var dark = 0, bright = 0
        rgba.withUnsafeBufferPointer { p in
            for index in 0..<pixelCount {
                let red = Int(p[index * 4]), green = Int(p[index * 4 + 1]), blue = Int(p[index * 4 + 2])
                r[red] += 1
                g[green] += 1
                b[blue] += 1
                let luma: Int = (red * 54 + green * 183 + blue * 19) >> 8      // Rec. 709 weights
                y[min(luma, 255)] += 1
                if max(red, green, blue) <= 2 { dark += 1 }
                if max(red, green, blue) >= 253 { bright += 1 }
            }
        }
        red = r
        green = g
        blue = b
        luminance = y
        self.pixelCount = pixelCount
        clippedShadows = Double(dark) / Double(pixelCount)
        clippedHighlights = Double(bright) / Double(pixelCount)
    }

    /// The common scale for drawing: the tallest bin, ignoring the two end
    /// bins so a clipped sky or black background does not flatten the rest.
    public var displayPeak: Int {
        var peak = 0
        for channel in [red, green, blue] {
            for count in channel[1..<(Self.binCount - 1)] where count > peak { peak = count }
        }
        if peak == 0 { peak = [red, green, blue].flatMap { $0 }.max() ?? 0 }
        return max(peak, 1)
    }

    /// Bin heights from 0 to 1 for drawing, on the common scale.
    public func normalised(_ bins: [Int]) -> [Double] {
        let peak = Double(displayPeak)
        return bins.map { min(Double($0) / peak, 1) }
    }
}
