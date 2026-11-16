import Foundation

/// Geometry and weight functions for masks. Kept free of any graphics
/// framework so the behaviour can be tested exactly.
public enum MaskMath {
    public struct Point: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// End points of a linear-gradient mask in pixels (origin top-left).
    /// The mask is fully applied at and before `full`, and absent at and
    /// beyond `none`. Angle 0 applies the mask to the top of the frame.
    public static func linearGradientPoints(mask: Mask, width: Double, height: Double) -> (full: Point, none: Point) {
        let centre = Point(x: mask.parameter("centerX") * width, y: mask.parameter("centerY") * height)
        let radians = mask.parameter("angle") * .pi / 180
        // Direction from "full" to "none"; pointing down the frame at angle 0.
        let direction = Point(x: -sin(radians), y: cos(radians))
        let half = mask.parameter("feather") * max(width, height) / 2
        return (Point(x: centre.x - direction.x * half, y: centre.y - direction.y * half),
                Point(x: centre.x + direction.x * half, y: centre.y + direction.y * half))
    }

    /// Centre and radii of a radial-gradient mask in pixels (origin top-left).
    /// The mask is fully applied inside `innerRadius` and absent beyond `outerRadius`.
    public static func radialGradient(mask: Mask, width: Double, height: Double)
        -> (centre: Point, innerRadius: Double, outerRadius: Double) {
        let outer = mask.parameter("radius") * min(width, height)
        let inner = outer * (1 - min(max(mask.parameter("feather"), 0), 1))
        return (Point(x: mask.parameter("centerX") * width, y: mask.parameter("centerY") * height), inner, outer)
    }

    /// Weight (0...1) of a luminance-range mask for a colour.
    public static func luminanceWeight(mask: Mask, color: RGB) -> Float {
        let low = Float(mask.parameter("low")), high = Float(mask.parameter("high"))
        let smooth = max(Float(mask.parameter("smoothness")), 0.001)
        let y = min(max(color.luma, 0), 1)
        let rise = ColorMath.smoothstep(low - smooth, low, y)
        let fall = high >= 1 ? 1 : 1 - ColorMath.smoothstep(high, high + smooth, y)
        return rise * fall
    }

    /// Weight (0...1) of a colour-range mask for a colour.
    public static func colorWeight(mask: Mask, color: RGB) -> Float {
        let hsl = ColorMath.rgbToHSL(color.clamped)
        let halfWidth = Float(mask.parameter("width")) / 2
        let distance = ColorMath.hueDistance(hsl.h, Float(mask.parameter("hue")))
        let hueWeight = 1 - ColorMath.smoothstep(halfWidth, halfWidth + 20, distance)
        let minimum = Float(mask.parameter("minSaturation"))
        return hueWeight * ColorMath.smoothstep(minimum, minimum + 0.1, hsl.s)
    }

    /// A grey-scale colour cube whose output is the mask weight; only valid
    /// for luminance-range and colour-range masks.
    public static func weightCube(mask: Mask, size: Int = 32) -> [Float]? {
        switch mask.kind {
        case .luminanceRange:
            return ColorTransform.makeCube(size: size) { let w = luminanceWeight(mask: mask, color: $0); return RGB(w, w, w) }
        case .colorRange:
            return ColorTransform.makeCube(size: size) { let w = colorWeight(mask: mask, color: $0); return RGB(w, w, w) }
        default:
            return nil
        }
    }
}
