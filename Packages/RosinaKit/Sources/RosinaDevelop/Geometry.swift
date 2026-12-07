import Foundation

/// Crop, straighten and perspective geometry.
public enum Geometry {
    /// Scale (0...1] of the largest rectangle with the image's own aspect
    /// ratio that fits inside the image after rotating it by `degrees`.
    public static func inscribedScale(width: Double, height: Double, degrees: Double) -> Double {
        let radians = abs(degrees) * .pi / 180
        let c = cos(radians), s = sin(radians)
        guard width > 0, height > 0 else { return 1 }
        return min(width / (width * c + height * s), height / (width * s + height * c))
    }

    /// Fraction by which the narrowed edge shrinks on each side for a
    /// perspective slider value of -100...100.
    public static func perspectiveInset(_ value: Double) -> Double {
        min(abs(value), 100) / 100 * 0.2
    }

    public struct Quad: Equatable, Sendable {
        public var topLeft: MaskMath.Point
        public var topRight: MaskMath.Point
        public var bottomRight: MaskMath.Point
        public var bottomLeft: MaskMath.Point
    }

    /// Corner positions (normalised, origin top-left) for a perspective
    /// correction. Positive vertical narrows the top edge; positive
    /// horizontal narrows the left edge.
    public static func perspectiveQuad(vertical: Double, horizontal: Double) -> Quad {
        let v = perspectiveInset(vertical), h = perspectiveInset(horizontal)
        let top = vertical > 0 ? v : 0, bottom = vertical < 0 ? v : 0
        let left = horizontal > 0 ? h : 0, right = horizontal < 0 ? h : 0
        return Quad(topLeft: .init(x: top, y: left), topRight: .init(x: 1 - top, y: right),
                    bottomRight: .init(x: 1 - bottom, y: 1 - right), bottomLeft: .init(x: bottom, y: 1 - left))
    }

    /// The rectangle (normalised) guaranteed to contain image content after
    /// `perspectiveQuad` has been applied.
    public static func perspectiveInnerRect(vertical: Double, horizontal: Double) -> CropRect {
        let v = perspectiveInset(vertical), h = perspectiveInset(horizontal)
        return CropRect(x: v, y: h, width: 1 - 2 * v, height: 1 - 2 * h)
    }

    /// Width-to-height ratio for an aspect identifier, or `nil` for a free crop.
    public static func aspectRatio(_ identifier: String, originalWidth: Double, originalHeight: Double) -> Double? {
        switch identifier {
        case "free": return nil
        case "original": return originalHeight > 0 ? originalWidth / originalHeight : nil
        default:
            let parts = identifier.split(separator: ":").compactMap { Double($0) }
            guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
            return parts[0] / parts[1]
        }
    }

    /// The largest centred crop with the given aspect ratio inside an image.
    public static func centredCrop(aspect: Double, imageWidth: Double, imageHeight: Double) -> CropRect {
        guard aspect > 0, imageWidth > 0, imageHeight > 0 else { return .full }
        let imageAspect = imageWidth / imageHeight
        if aspect >= imageAspect {
            let height = imageAspect / aspect
            return CropRect(x: 0, y: (1 - height) / 2, width: 1, height: height)
        }
        let width = aspect / imageAspect
        return CropRect(x: (1 - width) / 2, y: 0, width: width, height: 1)
    }
}
