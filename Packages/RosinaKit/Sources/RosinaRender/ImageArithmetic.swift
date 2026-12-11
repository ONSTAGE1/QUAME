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

    private static let ratioKernel = CIColorKernel(source: """
        kernel vec4 rosinaRatio(__sample a, __sample w) {
            return vec4(a.rgb / max(w.r, 1e-6), 1.0);
        }
        """)
    private static let chromaDistanceKernel = CIColorKernel(source: """
        kernel vec4 rosinaChromaDistance(__sample a, __sample b) {
            float sa = a.r + a.g + a.b, sb = b.r + b.g + b.b;
            vec3 ca = a.rgb / max(sa, 1e-4);
            vec3 cb = b.rgb / max(sb, 1e-4);
            // Near black, colour ratios are mostly noise: trust them less.
            float s = max(sa, sb);
            float d = length(ca - cb) * s / (s + 0.1);
            return vec4(d, d, d, 1.0);
        }
        """)
    private static let relativeDifferenceKernel = CIColorKernel(source: """
        kernel vec4 rosinaRelativeDifference(__sample a, __sample b, float lo) {
            float d = abs(a.r - b.r) / max(b.r, lo);
            return vec4(d, d, d, 1.0);
        }
        """)
    private static let shadingGainKernel = CIColorKernel(source: """
        kernel vec4 rosinaShadingGain(__sample s, __sample fine, __sample broad, __sample amount) {
            float f = max(fine.r, 1e-5) / max(broad.r, 1e-5);
            float g = clamp(pow(f, -amount.r), 0.33, 3.0);
            return vec4(s.rgb * g, s.a);
        }
        """)

    /// `a / w.r`, opaque: completes a normalised (weighted) blur when `a` is
    /// the blurred weighted image and `w` the blurred weight.
    static func ratio(_ a: CIImage, _ w: CIImage) -> CIImage {
        ratioKernel?.apply(extent: a.extent, arguments: [a, w]) ?? a
    }

    /// Distance between the chromaticities (colour with brightness divided
    /// out) of `a` and `b`, as grey. Shading does not change it; a different
    /// dye does. Scaled down near black, where chromaticity is mostly noise.
    static func chromaDistance(_ a: CIImage, _ b: CIImage) -> CIImage {
        chromaDistanceKernel?.apply(extent: a.extent, arguments: [a, b]) ?? a
    }

    /// `|a.r − b.r| / max(b.r, floor)`, as grey.
    static func relativeDifference(_ a: CIImage, _ b: CIImage, floor: Double = 0.02) -> CIImage {
        relativeDifferenceKernel?.apply(extent: a.extent, arguments: [a, b, floor]) ?? a
    }

    /// Multiplies colour by `(fine / broad)^−amount` (brightness in the red
    /// channels): divides out the shading between the two scales, leaving
    /// hue, saturation and finer detail as they were.
    static func shadingGain(_ image: CIImage, fine: CIImage, broad: CIImage, amount: CIImage) -> CIImage {
        shadingGainKernel?.apply(extent: image.extent, arguments: [image, fine, broad, amount]) ?? image
    }

    private static let fabricMembershipKernel = CIColorKernel(source: """
        vec3 rosinaFabricFeature(vec3 c, float l) {
            float s = c.r + c.g + c.b;
            vec3 k = c / max(s, 1e-4);
            float rel = s / (s + 0.02);
            return vec3(k.r * 3.0 * rel, k.g * 3.0 * rel, log2(max(l, 1e-5)) * 0.15);
        }
        float rosinaFabricDistance(vec3 f, vec3 c, float i, float count) {
            return i < count ? distance(f, c) : 1e6;
        }
        kernel vec4 rosinaFabricMembership(__sample s, __sample l, vec3 c0, vec3 c1, vec3 c2, vec3 c3, vec3 c4, vec3 c5,
                                           float count, float index, float limit) {
            vec3 f = rosinaFabricFeature(s.rgb, l.r);
            float best = rosinaFabricDistance(f, c0, 0.0, count); float which = 0.0;
            float d = rosinaFabricDistance(f, c1, 1.0, count); if (d < best) { best = d; which = 1.0; }
            d = rosinaFabricDistance(f, c2, 2.0, count); if (d < best) { best = d; which = 2.0; }
            d = rosinaFabricDistance(f, c3, 3.0, count); if (d < best) { best = d; which = 3.0; }
            d = rosinaFabricDistance(f, c4, 4.0, count); if (d < best) { best = d; which = 4.0; }
            d = rosinaFabricDistance(f, c5, 5.0, count); if (d < best) { best = d; which = 5.0; }
            float m = (abs(which - index) < 0.5) ? 1.0 - smoothstep(limit * 0.8, limit * 1.2, best) : 0.0;
            return vec4(m, m, m, 1.0);
        }
        """)

    /// Features that tell fabrics apart: chromaticity (trusted less near black,
    /// where it is mostly noise) and log brightness, scaled so that a fold's
    /// shading moves a pixel much less than a change of dye does. Must match
    /// `rosinaFabricFeature` in the membership kernel.
    static func fabricFeature(_ colour: SIMD3<Float>, luma: Float) -> SIMD3<Float> {
        let s = colour.x + colour.y + colour.z
        let k = colour / max(s, 1e-4)
        // Only near black (a few percent of white); a fold's shadow must not
        // change a colour's features much, or it would look like another dye.
        let rel = s / (s + 0.02)
        return SIMD3(k.x * 3 * rel, k.y * 3 * rel, log2(max(luma, 1e-5)) * 0.15)
    }

    /// Membership (grey) of fabric `index` among up to six colour centres
    /// (features; fabrics and prints): 1 where that centre is the nearest and
    /// within `limit`, fading to 0 beyond (a mixed edge pixel, belonging to none).
    static func fabricMembership(_ image: CIImage, luma: CIImage, centres: [SIMD3<Float>], index: Int,
                                 limit: Double = 0.4) -> CIImage? {
        guard !centres.isEmpty, index < centres.count else { return nil }
        let c = (0..<6).map { centres[min($0, centres.count - 1)] }
        var arguments: [Any] = [image, luma]
        arguments += c.map { CIVector(x: CGFloat($0.x), y: CGFloat($0.y), z: CGFloat($0.z)) }
        arguments += [Double(min(centres.count, 6)), Double(index), limit]
        return fabricMembershipKernel?.apply(extent: image.extent, arguments: arguments)
    }

    private static let applyGainKernel = CIColorKernel(source: """
        kernel vec4 rosinaApplyGain(__sample s, __sample g, __sample w) {
            float k = mix(1.0, clamp(g.r, 0.33, 3.0), clamp(w.r, 0.0, 1.0));
            return vec4(s.rgb * k, s.a);
        }
        """)

    private static let productKernel = CIColorKernel(source: """
        kernel vec4 rosinaProduct(__sample a, __sample b) {
            return vec4(a.rgb * b.r, 1.0);
        }
        """)

    /// `a × b.r`, opaque, unclamped (gains above 1 survive).
    static func product(_ a: CIImage, _ b: CIImage) -> CIImage {
        productKernel?.apply(extent: a.extent, arguments: [a, b]) ?? a
    }

    /// Multiplies colour by `mix(1, gain, weight)` (grey images; red used).
    static func applyGain(_ image: CIImage, gain: CIImage, weight: CIImage) -> CIImage {
        applyGainKernel?.apply(extent: image.extent, arguments: [image, gain, weight]) ?? image
    }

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
