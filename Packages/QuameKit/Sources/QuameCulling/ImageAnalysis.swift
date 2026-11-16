import Foundation

/// A rectangle in normalised image coordinates (origin top-left, 0...1).
public struct NormalizedRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var area: Double { max(width, 0) * max(height, 0) }
}

/// Measurements of one detected face.
public struct FaceMetrics: Codable, Equatable, Sendable {
    public var bounds: NormalizedRect
    /// 0 (closed) ... 1 (open); `nil` when the eyes could not be located.
    public var eyesOpen: Double?
    /// Apple Vision's face capture quality, 0...1, when available.
    public var captureQuality: Double?
    /// Head turn left/right and tilt, in radians, when available.
    public var yaw: Double?
    public var roll: Double?
    /// Sharpness of the face region, 0...1.
    public var sharpness: Double
    /// Mean brightness of the face region, 0...1.
    public var meanLuminance: Double

    public init(bounds: NormalizedRect, eyesOpen: Double?, captureQuality: Double?, yaw: Double?, roll: Double?,
                sharpness: Double, meanLuminance: Double) {
        self.bounds = bounds
        self.eyesOpen = eyesOpen
        self.captureQuality = captureQuality
        self.yaw = yaw
        self.roll = roll
        self.sharpness = sharpness
        self.meanLuminance = meanLuminance
    }
}

/// Everything measured from one photograph. Stored in the catalogue so that
/// scores can be recomputed instantly when the weights change.
public struct ImageAnalysis: Codable, Equatable, Sendable {
    /// Bumped when the measurements change meaning, to trigger re-analysis.
    public static let currentVersion = 1

    public var version = ImageAnalysis.currentVersion
    /// 0 (soft everywhere) ... 1 (crisp detail somewhere in the frame).
    public var sharpness: Double
    /// Likelihood, 0...1, that softness is directional (camera or subject motion).
    public var motionBlur: Double
    public var meanLuminance: Double
    /// Fraction of pixels at or near pure white / pure black.
    public var clippedHighlights: Double
    public var clippedShadows: Double
    /// 64-bit perceptual hash used to find similar frames.
    public var hash: UInt64
    public var faces: [FaceMetrics]
    /// The most salient region when no face was found.
    public var subjectBounds: NormalizedRect?

    public init(sharpness: Double, motionBlur: Double, meanLuminance: Double, clippedHighlights: Double,
                clippedShadows: Double, hash: UInt64, faces: [FaceMetrics] = [], subjectBounds: NormalizedRect? = nil) {
        self.sharpness = sharpness
        self.motionBlur = motionBlur
        self.meanLuminance = meanLuminance
        self.clippedHighlights = clippedHighlights
        self.clippedShadows = clippedShadows
        self.hash = hash
        self.faces = faces
        self.subjectBounds = subjectBounds
    }
}

/// An 8-bit brightness image used for pixel analysis.
public struct LumaImage: Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height, "pixel count must equal width × height")
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

/// Pixel-level measurements. Pure functions, so their behaviour is tested exactly.
public enum PixelAnalysis {
    /// Variance of the Laplacian (a standard focus measure) inside a pixel rectangle.
    static func laplacianVariance(_ image: LumaImage, x0: Int, y0: Int, x1: Int, y1: Int) -> Double {
        let left = max(x0, 1), top = max(y0, 1)
        let right = min(x1, image.width - 1), bottom = min(y1, image.height - 1)
        guard right > left, bottom > top else { return 0 }
        var sum = 0.0, sumOfSquares = 0.0
        var count = 0
        image.pixels.withUnsafeBufferPointer { p in
            for y in top..<bottom {
                let row = y * image.width
                for x in left..<right {
                    let index = row + x
                    let horizontal: Int = Int(p[index - 1]) + Int(p[index + 1])
                    let vertical: Int = Int(p[index - image.width]) + Int(p[index + image.width])
                    let centre: Int = 4 * Int(p[index])
                    let value = Double(horizontal + vertical - centre)
                    sum += value
                    sumOfSquares += value * value
                    count += 1
                }
            }
        }
        guard count > 0 else { return 0 }
        let mean = sum / Double(count)
        return max(sumOfSquares / Double(count) - mean * mean, 0)
    }

    /// Maps a Laplacian variance onto 0...1.
    static func normalisedSharpness(_ variance: Double) -> Double {
        min(max((log10(variance + 1) - 0.8) / 2.2, 0), 1)
    }

    /// Overall sharpness, 0...1. The frame is divided into tiles and a high
    /// percentile is used, so a photograph with a crisp subject and a soft
    /// background (shallow depth of field) still counts as sharp.
    public static func sharpness(_ image: LumaImage, tiles: Int = 8) -> Double {
        guard image.width >= tiles * 4, image.height >= tiles * 4 else {
            return normalisedSharpness(laplacianVariance(image, x0: 0, y0: 0, x1: image.width, y1: image.height))
        }
        var variances: [Double] = []
        for tileY in 0..<tiles {
            for tileX in 0..<tiles {
                variances.append(laplacianVariance(
                    image,
                    x0: tileX * image.width / tiles, y0: tileY * image.height / tiles,
                    x1: (tileX + 1) * image.width / tiles, y1: (tileY + 1) * image.height / tiles))
            }
        }
        variances.sort()
        return normalisedSharpness(variances[min(variances.count - 1, Int(Double(variances.count) * 0.9))])
    }

    /// Sharpness, 0...1, inside a normalised rectangle (for example a face).
    public static func sharpness(_ image: LumaImage, in rect: NormalizedRect) -> Double {
        let (x0, y0, x1, y1) = pixelBounds(rect, image)
        return normalisedSharpness(laplacianVariance(image, x0: x0, y0: y0, x1: x1, y1: y1))
    }

    static func pixelBounds(_ rect: NormalizedRect, _ image: LumaImage) -> (Int, Int, Int, Int) {
        let x0 = min(max(Int(rect.x * Double(image.width)), 0), image.width)
        let y0 = min(max(Int(rect.y * Double(image.height)), 0), image.height)
        let x1 = min(max(Int((rect.x + rect.width) * Double(image.width)), x0), image.width)
        let y1 = min(max(Int((rect.y + rect.height) * Double(image.height)), y0), image.height)
        return (x0, y0, x1, y1)
    }

    /// How strongly image gradients share one direction, 0 (none) ... 1 (all).
    /// Motion blur removes detail along the motion, leaving one-directional gradients.
    public static func gradientCoherence(_ image: LumaImage) -> Double {
        guard image.width > 2, image.height > 2 else { return 0 }
        var xx = 0.0, yy = 0.0, xy = 0.0
        image.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(image.height - 1) {
                let row = y * image.width
                for x in 1..<(image.width - 1) {
                    let east: Int = Int(p[row + x + 1]), west: Int = Int(p[row + x - 1])
                    let south: Int = Int(p[row + x + image.width]), north: Int = Int(p[row + x - image.width])
                    let gx = Double(east - west)
                    let gy = Double(south - north)
                    xx += gx * gx
                    yy += gy * gy
                    xy += gx * gy
                }
            }
        }
        let trace = xx + yy
        guard trace > 0 else { return 0 }
        let difference = ((xx - yy) * (xx - yy) + 4 * xy * xy).squareRoot()
        return min(max(difference / trace, 0), 1)
    }

    /// Likelihood, 0...1, that a photograph is soft because of motion.
    public static func motionBlur(sharpness: Double, coherence: Double) -> Double {
        min(max(coherence * (1 - sharpness) * 1.6, 0), 1)
    }

    public struct ExposureStatistics: Equatable, Sendable {
        public var mean: Double
        public var clippedHighlights: Double
        public var clippedShadows: Double
    }

    public static func exposure(_ image: LumaImage) -> ExposureStatistics {
        guard !image.pixels.isEmpty else { return ExposureStatistics(mean: 0, clippedHighlights: 0, clippedShadows: 0) }
        var total = 0, bright = 0, dark = 0
        for value in image.pixels {
            total += Int(value)
            if value >= 250 { bright += 1 }
            if value <= 5 { dark += 1 }
        }
        let count = Double(image.pixels.count)
        return ExposureStatistics(mean: Double(total) / count / 255, clippedHighlights: Double(bright) / count,
                                  clippedShadows: Double(dark) / count)
    }

    public static func meanLuminance(_ image: LumaImage, in rect: NormalizedRect) -> Double {
        let (x0, y0, x1, y1) = pixelBounds(rect, image)
        guard x1 > x0, y1 > y0 else { return 0 }
        var total = 0
        for y in y0..<y1 {
            for x in x0..<x1 { total += Int(image.pixels[y * image.width + x]) }
        }
        return Double(total) / Double((x1 - x0) * (y1 - y0)) / 255
    }

    /// Difference hash: the frame is averaged down to 9×8 cells and each bit
    /// records whether a cell is brighter than its right-hand neighbour.
    /// Similar frames differ in only a few bits.
    public static func differenceHash(_ image: LumaImage) -> UInt64 {
        guard image.width >= 9, image.height >= 8 else { return 0 }
        var cells = [Double](repeating: 0, count: 72)
        for cellY in 0..<8 {
            let y0 = cellY * image.height / 8, y1 = max((cellY + 1) * image.height / 8, y0 + 1)
            for cellX in 0..<9 {
                let x0 = cellX * image.width / 9, x1 = max((cellX + 1) * image.width / 9, x0 + 1)
                var total = 0
                for y in y0..<y1 {
                    for x in x0..<x1 { total += Int(image.pixels[y * image.width + x]) }
                }
                cells[cellY * 9 + cellX] = Double(total) / Double((x1 - x0) * (y1 - y0))
            }
        }
        var hash: UInt64 = 0
        for cellY in 0..<8 {
            for cellX in 0..<8 where cells[cellY * 9 + cellX] > cells[cellY * 9 + cellX + 1] {
                hash |= 1 << UInt64(cellY * 8 + cellX)
            }
        }
        return hash
    }

    public static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }
}

/// Eye-openness from the outline of an eye.
public enum EyeGeometry {
    /// Ratio of an eye outline's height to its width, measured along and
    /// across the line between its two most distant points, so head tilt
    /// does not matter. Points must be in a space with square pixels.
    public static func aspectRatio(_ points: [(x: Double, y: Double)]) -> Double? {
        guard points.count >= 4 else { return nil }
        var best = 0.0
        var axis = (x: 1.0, y: 0.0)
        for i in 0..<points.count {
            for j in (i + 1)..<points.count {
                let dx = points[j].x - points[i].x, dy = points[j].y - points[i].y
                let length = (dx * dx + dy * dy).squareRoot()
                if length > best {
                    best = length
                    axis = (dx / length, dy / length)
                }
            }
        }
        guard best > 0 else { return nil }
        let across = points.map { -$0.x * axis.y + $0.y * axis.x }
        return ((across.max() ?? 0) - (across.min() ?? 0)) / best
    }

    /// Converts an aspect ratio to openness, 0 (closed) ... 1 (open).
    public static func openness(aspectRatio: Double) -> Double {
        let t = min(max((aspectRatio - 0.14) / (0.26 - 0.14), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
