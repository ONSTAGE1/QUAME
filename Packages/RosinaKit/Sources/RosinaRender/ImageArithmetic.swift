#if canImport(CoreImage)
import CoreImage

/// Per-pixel arithmetic with explicit results.
///
/// Built-in filters such as CIColorMatrix work on premultiplied colour, so an
/// intermediate image with alpha 0 loses its colour entirely; tricks like
/// "scale by −1 with alpha 0, then add" silently give the wrong answer. These
/// small kernels keep the first image's alpha and do exactly the sum asked.
enum ImageArithmetic {
    private static let addScaledKernel = CIColorKernel(source: """
        kernel vec4 rosinaAddScaled(__sample a, __sample b, float k, float c) {
            return vec4(a.rgb + k * b.rgb + vec3(c), a.a);
        }
        """)
    private static let absoluteDifferenceKernel = CIColorKernel(source: """
        kernel vec4 rosinaAbsDiff(__sample a, __sample b) {
            return vec4(abs(a.rgb - b.rgb), a.a);
        }
        """)
    private static let packKernel = CIColorKernel(source: """
        kernel vec4 rosinaPack(__sample r, __sample g, __sample b) {
            return vec4(r.r, g.r, b.r, 1.0);
        }
        """)
    private static let unpremultiplyKernel = CIColorKernel(source: """
        kernel vec4 rosinaOpaque(__sample s) {
            return s.a > 1e-6 ? vec4(s.rgb / s.a, 1.0) : vec4(0.0, 0.0, 0.0, 1.0);
        }
        """)
    private static let noiseKernel = CIColorKernel(source: """
        kernel vec4 rosinaNoise(__sample s) {
            return vec4(s.a, s.a, s.a, 1.0);
        }
        """)
    private static let mergeKernel = CIColorKernel(source: """
        kernel vec4 rosinaMerge(__sample r, __sample g, __sample b) {
            return vec4(r.r, g.g, b.b, g.a);
        }
        """)

    /// `a + k·b + c` per colour channel, keeping `a`'s alpha.
    static func addScaled(_ a: CIImage, _ b: CIImage, by k: Double, plus c: Double = 0) -> CIImage {
        addScaledKernel?.apply(extent: a.extent, arguments: [a, b, k, c]) ?? a
    }

    /// `|a − b|` per colour channel, keeping `a`'s alpha.
    static func absoluteDifference(_ a: CIImage, _ b: CIImage) -> CIImage {
        absoluteDifferenceKernel?.apply(extent: a.extent, arguments: [a, b]) ?? a
    }

    /// The red channels of three images as red, green and blue; opaque.
    static func pack(_ r: CIImage, _ g: CIImage, _ b: CIImage) -> CIImage {
        packKernel?.apply(extent: r.extent, arguments: [r, g, b]) ?? r
    }

    /// Divides colour by coverage once and makes the result opaque: turns a
    /// blurred premultiplied image into the weighted average of what was covered.
    static func opaqueAverage(_ image: CIImage) -> CIImage {
        unpremultiplyKernel?.apply(extent: image.extent, arguments: [image]) ?? image
    }

    /// Grey noise, uniform in 0...1, opaque. CIRandomGenerator's colour is
    /// premultiplied by a random alpha, so filtering it directly divides by
    /// values near zero (white specks); its alpha alone is uniform.
    static func uniformNoise(extent: CGRect, offset: CGPoint = .zero) -> CIImage? {
        guard let random = CIFilter(name: "CIRandomGenerator")?.outputImage else { return nil }
        let shifted = random.transformed(by: CGAffineTransform(translationX: offset.x, y: offset.y))
        return noiseKernel?.apply(extent: extent, arguments: [shifted])
    }

    /// Red from `r`, green from `g`, blue from `b`, alpha from `g`.
    static func merge(red r: CIImage, green g: CIImage, blue b: CIImage) -> CIImage {
        mergeKernel?.apply(extent: g.extent, arguments: [r, g, b]) ?? g
    }
}
#endif
