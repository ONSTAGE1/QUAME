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
            return vec3(k.r * 3.0, k.g * 3.0, log2(max(l, 1e-5)) * 0.15);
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

    /// Features that tell fabrics apart: chromaticity and log brightness
    /// (measured on a denoised copy), scaled so that a fold's
    /// shading moves a pixel much less than a change of dye does. Must match
    /// `rosinaFabricFeature` in the membership kernel.
    static func fabricFeature(_ colour: SIMD3<Float>, luma: Float) -> SIMD3<Float> {
        let s = colour.x + colour.y + colour.z
        let k = colour / max(s, 1e-4)
        // Chromaticity is not scaled by brightness: a fold's shadow must leave
        // a colour's features where they are, or it would look like another dye.
        return SIMD3(k.x * 3, k.y * 3, log2(max(luma, 1e-5)) * 0.15)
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

    private static let chooseKernel = CIColorKernel(source: """
        kernel vec4 rosinaChoose(__sample a, __sample ca, __sample b, __sample cb) {
            return cb.r < ca.r ? b : a;
        }
        """)

    /// Per pixel, `b` where its cost `cb` is lower than `ca`, else `a`.
    static func choose(_ a: CIImage, cost ca: CIImage, or b: CIImage, cost cb: CIImage) -> CIImage {
        chooseKernel?.apply(extent: a.extent, arguments: [a, ca, b, cb]) ?? a
    }

    private static let pileSheenKernel = CIColorKernel(source: """
        kernel vec4 rosinaPileSheen(__sample f, __sample b) {
            float bb = dot(b.rgb, b.rgb), sb = b.r + b.g + b.b;
            float bf = dot(b.rgb, f.rgb), sf = f.r + f.g + f.b;
            float det = 3.0 * bb - sb * sb;
            float spread = det / max(3.0 * bb, 1e-8);
            float w = det > 1e-10 ? (bb * sf - sb * bf) / det : 0.0;
            float trust = smoothstep(0.15, 0.35, spread);
            float white = max(w, 0.0) * trust;
            return vec4(white, white, white, 1.0);
        }
        """)

    /// The white light a pile fabric's sheen adds (velvet catching the light
    /// on a fold), linear, as grey: the least-squares split of the local
    /// colour `fine` into the smooth cloth `broad` times a shade plus white.
    /// None where the cloth is too near grey to tell white from shade.
    static func pileSheen(fine: CIImage, broad: CIImage) -> CIImage {
        pileSheenKernel?.apply(extent: fine.extent, arguments: [fine, broad]) ?? CIImage(color: .black).cropped(to: fine.extent)
    }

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

    // MARK: Gloss (leather, satin, PVC): crease highlights

    private static let glossExcessKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossExcess(__sample a, __sample b, float lo) {
            float d = max(a.r - b.r, 0.0) / max(b.r, lo);
            return vec4(d, d, d, 1.0);
        }
        """)
    private static let glossPeakKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossPeak(__sample a, __sample b, __sample m) {
            float d = max(a.r - b.r, 0.0) * m.r;
            return vec4(d, d, d, 1.0);
        }
        """)
    private static let glossStepKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossStep(__sample c, __sample e, __sample w, __sample n, __sample s) {
            float d = max(max(abs(c.r - e.r), abs(c.r - w.r)), max(abs(c.r - n.r), abs(c.r - s.r)));
            return vec4(d, d, d, 1.0);
        }
        """)
    private static let glossHardnessKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossHardness(__sample st, __sample pk, __sample bo, __sample inner, float tex) {
            float t = max(st.r - 1.5 * tex, 0.0) / max(pk.r, 0.002);
            float strong = smoothstep(0.3, 0.5, pk.r / max(bo.r, 0.0005));
            float h = smoothstep(0.6, 0.75, t) * strong * inner.r;
            return vec4(h, h, h, 1.0);
        }
        """)
    private static let glossSeedKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossSeed(__sample c, __sample cb, __sample bo, __sample x, __sample hd, __sample inner) {
            float lb = dot(cb.rgb, vec3(0.2126, 0.7152, 0.0722));
            vec3 e = c.rgb - cb.rgb * (bo.r / max(lb, 1e-5));
            float se = e.r + e.g + e.b;
            vec3 k = e / max(se, 1e-6);
            float dist = length(k - vec3(0.333333));
            float neutral = se > 0.0 ? 1.0 - smoothstep(0.06, 0.09, dist) : 0.0;
            float v = smoothstep(0.5, 0.8, x.r) * neutral * (1.0 - hd.r) * inner.r;
            return vec4(v, v, v, 1.0);
        }
        """)
    private static let glossChromaKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossChroma(__sample cb) {
            float s = cb.r + cb.g + cb.b;
            vec3 k = cb.rgb / max(s, 1e-5);
            float dt = 3.0 * dot(k, k) - 1.0;
            float sig = max(max(cb.r, cb.g), cb.b) - min(min(cb.r, cb.g), cb.b);
            float w = smoothstep(0.06, 0.15, dt) * smoothstep(0.004, 0.012, sig);
            return vec4(w, w, w, 1.0);
        }
        """)
    private static let glossSplitKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossSplit(__sample c, __sample d, __sample sup, vec3 k, float kk, float dt) {
            // least squares c = a*k + h*(1,1,1), with k.r + k.g + k.b = 1
            float q = max(dt, 0.06);
            float sc = c.r + c.g + c.b; float kc = dot(k, c.rgb);
            float sd = d.r + d.g + d.b; float kd = dot(k, d.rgb);
            float a = (3.0 * kc - sc) / q;
            float hRaw = (kk * sc - kc) / q;
            float hDen = (kk * sd - kd) / q;
            float h = mix(hDen, hRaw, clamp(sup.r, 0.0, 1.0));
            vec3 r = c.rgb - a * k - vec3(hRaw);
            float res = length(r) / (length(c.rgb) + 0.01);
            return vec4(a, h, res, 1.0);
        }
        """)
    private static let glossTrustKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossTrust(__sample sp, __sample ab, __sample m, __sample hd) {
            float inplane = 1.0 - smoothstep(0.04, 0.08, sp.b);
            float consistent = smoothstep(0.15, 0.25, sp.r / max(ab.r, 1e-5));
            float t = m.r * inplane * consistent * (1.0 - hd.r);
            return vec4(t, t, t, 1.0);
        }
        """)
    private static let glossSpecularKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossSpecular(__sample sp) {
            float h = max(sp.g, 0.0);
            return vec4(h, h, h, 1.0);
        }
        """)
    private static let glossRemoveKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossRemove(__sample c, __sample l, __sample ld, __sample b, __sample ta,
                                      __sample sp, __sample tc, __sample wc, __sample cb, float amount) {
            float ratio = clamp(b.r / max(ld.r, 1e-6), 1e-4, 1.0);
            float reach = smoothstep(0.1, 0.6, ta.r);
            float ha = max(l.r * (1.0 - pow(ratio, reach)), 0.0);
            float hc = max(sp.g, 0.0) * tc.r;
            float w = clamp(wc.r, 0.0, 1.0);
            float h = min(mix(ha, hc, w) * amount, min(min(c.r, c.g), c.b));
            vec3 outc = c.rgb - vec3(h);
            // clipped coloured highlight: no dye left; use the cloth around at the envelope's brightness
            float lb = dot(cb.rgb, vec3(0.2126, 0.7152, 0.0722));
            vec3 fillc = cb.rgb * (b.r / max(lb, 1e-5));
            float clip = smoothstep(0.85, 0.97, max(max(c.r, c.g), c.b)) * reach * w * amount;
            return vec4(mix(outc, fillc, clip), c.a);
        }
        """)
    private static let glossAddWhiteKernel = CIColorKernel(source: """
        kernel vec4 rosinaGlossAddWhite(__sample c, __sample h, __sample w, float amount) {
            return vec4(c.rgb + vec3(max(h.r, 0.0) * clamp(w.r, 0.0, 1.0) * amount), c.a);
        }
        """)

    /// False if any gloss kernel failed to compile: shiny mode then stays off (the fallbacks below are not safe to gate on).
    static var glossKernelsAvailable: Bool {
        let all: [CIColorKernel?] = [glossExcessKernel, glossPeakKernel, glossStepKernel, glossHardnessKernel, glossSeedKernel,
                                     glossChromaKernel, glossSplitKernel, glossTrustKernel, glossSpecularKernel,
                                     glossRemoveKernel, glossAddWhiteKernel]
        return all.allSatisfy { $0 != nil }
    }
    static func glossExcess(_ a: CIImage, over b: CIImage, lo: Double = 0.0005) -> CIImage {
        glossExcessKernel?.apply(extent: a.extent, arguments: [a, b, lo]) ?? a }
    static func glossPeak(_ a: CIImage, minus b: CIImage, within m: CIImage) -> CIImage {
        glossPeakKernel?.apply(extent: a.extent, arguments: [a, b, m]) ?? a }
    static func neighbourStep(_ l: CIImage) -> CIImage {
        let e = l.extent
        func shifted(_ dx: CGFloat, _ dy: CGFloat) -> CIImage {
            l.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: e) }
        return glossStepKernel?.apply(extent: e, arguments: [l, shifted(1, 0), shifted(-1, 0), shifted(0, 1), shifted(0, -1)]) ?? l
    }
    static func glossHardness(step: CIImage, peak: CIImage, envelope: CIImage, inner: CIImage, texture: Double) -> CIImage {
        glossHardnessKernel?.apply(extent: step.extent, arguments: [step, peak, envelope, inner, texture]) ?? step }
    static func glossSeeds(denoised: CIImage, background: CIImage, envelope: CIImage, excess: CIImage,
                           hardDilated: CIImage, inner: CIImage) -> CIImage {
        glossSeedKernel?.apply(extent: denoised.extent, arguments: [denoised, background, envelope, excess, hardDilated, inner]) ?? denoised }
    static func glossChroma(_ background: CIImage) -> CIImage {
        glossChromaKernel?.apply(extent: background.extent, arguments: [background]) ?? background }
    static func glossSplit(_ image: CIImage, denoised: CIImage, support: CIImage, dye k: SIMD3<Double>) -> CIImage {
        let kk = (k * k).sum()
        return glossSplitKernel?.apply(extent: image.extent, arguments: [image, denoised, support,
            CIVector(x: CGFloat(k.x), y: CGFloat(k.y), z: CGFloat(k.z)), kk, 3 * kk - 1]) ?? image
    }
    static func glossTrust(split: CIImage, diffuseScale: CIImage, mask: CIImage, hardDilated: CIImage) -> CIImage {
        glossTrustKernel?.apply(extent: split.extent, arguments: [split, diffuseScale, mask, hardDilated]) ?? split }
    static func glossSpecularPart(_ split: CIImage) -> CIImage {
        glossSpecularKernel?.apply(extent: split.extent, arguments: [split]) ?? split }
    static func glossRemove(_ image: CIImage, luma: CIImage, denoisedLuma: CIImage, envelope: CIImage, support: CIImage,
                            split: CIImage, trust: CIImage, chroma: CIImage, background: CIImage, amount: Double) -> CIImage {
        glossRemoveKernel?.apply(extent: image.extent, arguments: [image, luma, denoisedLuma, envelope, support, split, trust,
                                                                   chroma, background, amount]) ?? image }
    static func glossAddWhite(_ image: CIImage, _ sheen: CIImage, weight: CIImage, amount: Double) -> CIImage {
        glossAddWhiteKernel?.apply(extent: image.extent, arguments: [image, sheen, weight, amount]) ?? image }
}
#endif
