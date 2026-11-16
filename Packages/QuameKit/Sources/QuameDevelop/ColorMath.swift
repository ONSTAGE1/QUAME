import Foundation

/// An RGB colour with display-encoded (sRGB) components, nominally 0...1.
public struct RGB: Equatable, Sendable {
    public var r: Float
    public var g: Float
    public var b: Float
    public init(_ r: Float, _ g: Float, _ b: Float) { self.r = r; self.g = g; self.b = b }

    public var luma: Float { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    public var clamped: RGB { RGB(min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1)) }
}

enum ColorMath {
    static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        guard edge1 > edge0 else { return x < edge0 ? 0 : 1 }
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Returns hue in degrees 0..<360, saturation and lightness 0...1.
    static func rgbToHSL(_ c: RGB) -> (h: Float, s: Float, l: Float) {
        let maxC = max(c.r, c.g, c.b), minC = min(c.r, c.g, c.b)
        let l = (maxC + minC) / 2
        let delta = maxC - minC
        guard delta > 1e-6 else { return (0, 0, l) }
        let s = delta / (1 - abs(2 * l - 1) + 1e-6)
        var h: Float
        if maxC == c.r {
            h = (c.g - c.b) / delta
            if h < 0 { h += 6 }
        } else if maxC == c.g {
            h = (c.b - c.r) / delta + 2
        } else {
            h = (c.r - c.g) / delta + 4
        }
        return (h * 60, min(s, 1), l)
    }

    static func hslToRGB(h: Float, s: Float, l: Float) -> RGB {
        let chroma = (1 - abs(2 * l - 1)) * s
        var hue = h.truncatingRemainder(dividingBy: 360)
        if hue < 0 { hue += 360 }
        let sector = hue / 60
        let x = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let m = l - chroma / 2
        let (r, g, b): (Float, Float, Float)
        switch Int(sector) {
        case 0: (r, g, b) = (chroma, x, 0)
        case 1: (r, g, b) = (x, chroma, 0)
        case 2: (r, g, b) = (0, chroma, x)
        case 3: (r, g, b) = (0, x, chroma)
        case 4: (r, g, b) = (x, 0, chroma)
        default: (r, g, b) = (chroma, 0, x)
        }
        return RGB(r + m, g + m, b + m)
    }

    /// Smallest absolute difference between two hues, in degrees (0...180).
    static func hueDistance(_ a: Float, _ b: Float) -> Float {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }

    /// Interpolates per-band values around the hue circle. `centers` must be
    /// ascending hues in degrees; the weights form a partition of unity.
    static func bandBlend(hue: Float, centers: [Float], values: [Float]) -> Float {
        let count = centers.count
        for index in 0..<count {
            let start = centers[index]
            let end = index + 1 < count ? centers[index + 1] : centers[0] + 360
            var h = hue
            if h < centers[0] { h += 360 }
            if h >= start && h < end {
                let t = (h - start) / (end - start)
                return values[index] * (1 - t) + values[(index + 1) % count] * t
            }
        }
        return values[0]
    }
}

/// Linear-light channel gains for exposure and white balance. These are
/// applied before the colour lookup table, in the renderer's linear space.
public enum ExposureWhiteBalance {
    /// - Parameters:
    ///   - exposure: stops (EV).
    ///   - temperature: -100 (cooler) ... 100 (warmer).
    ///   - tint: -100 (greener) ... 100 (more magenta).
    public static func gains(exposure: Double, temperature: Double, tint: Double) -> (r: Double, g: Double, b: Double) {
        let t = temperature / 100, n = tint / 100
        var r = pow(2, 0.45 * t + 0.12 * n)
        var g = pow(2, -0.28 * n)
        var b = pow(2, -0.45 * t + 0.12 * n)
        // Keep overall brightness constant so white balance does not act as exposure.
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let scale = pow(2, exposure) / luminance
        r *= scale; g *= scale; b *= scale
        return (r, g, b)
    }
}

/// The per-pixel colour transform defined by a set of edit settings:
/// channel mixer, calibration, profile, tone, dehaze, curves, HSL,
/// vibrance/saturation and colour grading.
///
/// It works on display-encoded sRGB values and is baked into a 3D lookup
/// table that the renderer applies on the GPU. Exposure and white balance
/// are handled separately (see `ExposureWhiteBalance`).
public struct ColorTransform: Sendable {
    private static let hslCenters: [Float] = HSLBand.allCases.map { Float($0.centerHue) }
    private static let primaryCenters: [Float] = [0, 120, 240]

    private let mixer: [Float]?            // 3x3 row-major, nil when identity
    private let calibrationHue: [Float]?   // per primary, degrees
    private let calibrationSat: [Float]?   // per primary, scale offsets
    private let contrast: Float
    private let highlights: Float
    private let shadows: Float
    private let whites: Float
    private let blacks: Float
    private let dehaze: Float
    private let masterCurve: ToneCurve
    private let redCurve: ToneCurve
    private let greenCurve: ToneCurve
    private let blueCurve: ToneCurve
    private let hslHue: [Float]?
    private let hslSat: [Float]?
    private let hslLum: [Float]?
    private let vibrance: Float
    private let saturationScale: Float
    private let warmth: Float
    private let grading: [(offset: RGB, luminance: Float)]?
    private let gradingBalance: Float
    public let isIdentity: Bool

    public init(_ settings: EditSettings) {
        func value(_ id: AdjustmentID) -> Float { Float(settings[id]) }

        var mix: [Float] = []
        for output in Primary.allCases {
            for input in Primary.allCases { mix.append(value(.mixer(output: output, input: input)) / 100) }
        }
        mixer = mix == [1, 0, 0, 0, 1, 0, 0, 0, 1] ? nil : mix

        let calHue = Primary.allCases.map { value(.calibrationHue($0)) / 100 * 30 }
        let calSat = Primary.allCases.map { value(.calibrationSaturation($0)) / 100 * 0.6 }
        let hasCalibration = (calHue + calSat).contains { $0 != 0 }
        calibrationHue = hasCalibration ? calHue : nil
        calibrationSat = hasCalibration ? calSat : nil

        var contrastValue = value(.contrast) / 100
        var saturation = 1 + value(.saturation) / 100
        var warm: Float = 0
        switch settings.profile {
        case .standard: break
        case .neutral: contrastValue -= 0.15; saturation *= 0.92
        case .vivid: contrastValue += 0.15; saturation *= 1.22
        case .portrait: contrastValue -= 0.05; saturation *= 0.95; warm = 0.015
        case .monochrome: saturation = 0
        }
        contrast = min(max(contrastValue, -1), 1)
        saturationScale = max(saturation, 0)
        warmth = warm
        highlights = value(.highlights) / 100
        shadows = value(.shadows) / 100
        whites = value(.whites) / 100
        blacks = value(.blacks) / 100
        dehaze = value(.dehaze) / 100
        vibrance = value(.vibrance) / 100

        masterCurve = ToneCurve(points: settings.curves.master)
        redCurve = ToneCurve(points: settings.curves.red)
        greenCurve = ToneCurve(points: settings.curves.green)
        blueCurve = ToneCurve(points: settings.curves.blue)

        let hue = HSLBand.allCases.map { value(.hsl($0, .hue)) / 100 * 30 }
        let sat = HSLBand.allCases.map { value(.hsl($0, .saturation)) / 100 }
        let lum = HSLBand.allCases.map { value(.hsl($0, .luminance)) / 100 * 0.3 }
        let hasHSL = (hue + sat + lum).contains { $0 != 0 }
        hslHue = hasHSL ? hue : nil
        hslSat = hasHSL ? sat : nil
        hslLum = hasHSL ? lum : nil

        var zones: [(offset: RGB, luminance: Float)] = []
        var hasGrading = false
        for zone in GradingZone.allCases {
            let amount = value(.gradingSaturation(zone)) / 100
            let luminance = value(.gradingLuminance(zone)) / 100 * 0.25
            let pure = ColorMath.hslToRGB(h: value(.gradingHue(zone)), s: 1, l: 0.5)
            let offset = RGB((pure.r - 0.5) * amount * 0.5, (pure.g - 0.5) * amount * 0.5, (pure.b - 0.5) * amount * 0.5)
            if amount != 0 || luminance != 0 { hasGrading = true }
            zones.append((offset, luminance))
        }
        grading = hasGrading ? zones : nil
        gradingBalance = value(.gradingBalance) / 100

        let hasTone = contrast != 0 || highlights != 0 || shadows != 0 || whites != 0 || blacks != 0
        isIdentity = mixer == nil && !hasCalibration && !hasTone && dehaze == 0
            && masterCurve.isIdentity && redCurve.isIdentity && greenCurve.isIdentity && blueCurve.isIdentity
            && !hasHSL && vibrance == 0 && saturationScale == 1 && warmth == 0 && !hasGrading
    }

    /// The tone response applied to luminance (0...1 in, 0...1 out).
    public func toneResponse(_ y: Float) -> Float {
        var v = min(max(y, 0), 1)
        // Whites and blacks move the ends of the range; highlights and
        // shadows lift or lower the upper and lower mid-tones.
        v += whites * 0.2 * v * v * v * v
        v += blacks * 0.2 * powf(1 - v, 4)
        v += highlights * 0.14 * 6.75 * v * v * (1 - v)
        v += shadows * 0.14 * 6.75 * v * (1 - v) * (1 - v)
        v = min(max(v, 0), 1)
        if contrast != 0 {
            let s = v * v * (3 - 2 * v)
            v += contrast * (s - v)
        }
        return min(max(v, 0), 1)
    }

    public func apply(_ input: RGB) -> RGB {
        if isIdentity { return input.clamped }
        var c = input.clamped

        if let mixer {
            c = RGB(mixer[0] * c.r + mixer[1] * c.g + mixer[2] * c.b,
                    mixer[3] * c.r + mixer[4] * c.g + mixer[5] * c.b,
                    mixer[6] * c.r + mixer[7] * c.g + mixer[8] * c.b).clamped
        }

        if let calibrationHue, let calibrationSat {
            let hsl = ColorMath.rgbToHSL(c)
            if hsl.s > 0 {
                let shift = ColorMath.bandBlend(hue: hsl.h, centers: Self.primaryCenters, values: calibrationHue)
                let scale = 1 + ColorMath.bandBlend(hue: hsl.h, centers: Self.primaryCenters, values: calibrationSat)
                c = ColorMath.hslToRGB(h: hsl.h + shift, s: min(max(hsl.s * scale, 0), 1), l: hsl.l)
            }
        }

        if warmth != 0 { c = RGB(c.r * (1 + warmth), c.g, c.b * (1 - warmth)) }

        // Tone: reshape luminance, keep the colour ratios.
        let y = c.luma
        let toned = toneResponse(y)
        if toned != y {
            if y > 1e-4 {
                let ratio = toned / y
                c = RGB(c.r * ratio, c.g * ratio, c.b * ratio)
            } else {
                c = RGB(c.r + toned - y, c.g + toned - y, c.b + toned - y)
            }
            c = c.clamped
        }

        if dehaze != 0 {
            // Simplified dehaze: remove (or add) a uniform veil and restore colour.
            let veil = 0.12 * dehaze
            c = RGB((c.r - veil) / (1 - veil), (c.g - veil) / (1 - veil), (c.b - veil) / (1 - veil)).clamped
            let luma = c.luma, boost = 1 + 0.2 * dehaze
            c = RGB(luma + (c.r - luma) * boost, luma + (c.g - luma) * boost, luma + (c.b - luma) * boost).clamped
        }

        if !masterCurve.isIdentity {
            c = RGB(masterCurve.evaluate(c.r), masterCurve.evaluate(c.g), masterCurve.evaluate(c.b))
        }
        if !redCurve.isIdentity { c.r = redCurve.evaluate(c.r) }
        if !greenCurve.isIdentity { c.g = greenCurve.evaluate(c.g) }
        if !blueCurve.isIdentity { c.b = blueCurve.evaluate(c.b) }

        if let hslHue, let hslSat, let hslLum {
            let hsl = ColorMath.rgbToHSL(c)
            if hsl.s > 0 {
                let shift = ColorMath.bandBlend(hue: hsl.h, centers: Self.hslCenters, values: hslHue)
                let scale = 1 + ColorMath.bandBlend(hue: hsl.h, centers: Self.hslCenters, values: hslSat)
                let lift = ColorMath.bandBlend(hue: hsl.h, centers: Self.hslCenters, values: hslLum) * hsl.s
                c = ColorMath.hslToRGB(h: hsl.h + shift, s: min(max(hsl.s * scale, 0), 1),
                                       l: min(max(hsl.l + lift, 0), 1))
            }
        }

        if vibrance != 0 || saturationScale != 1 {
            let maxC = max(c.r, c.g, c.b), minC = min(c.r, c.g, c.b)
            let current = maxC > 1e-5 ? (maxC - minC) / maxC : 0
            // Vibrance acts most on muted colours and least on already vivid ones.
            let factor = max(0, (1 + vibrance * (1 - current)) * saturationScale)
            let luma = c.luma
            c = RGB(luma + (c.r - luma) * factor, luma + (c.g - luma) * factor, luma + (c.b - luma) * factor).clamped
        }

        if let grading {
            let luma = min(max(c.luma, 0), 1)
            let balanced = powf(luma, powf(2, -gradingBalance))
            let shadowWeight = (1 - balanced) * (1 - balanced)
            let highlightWeight = balanced * balanced
            let weights = [shadowWeight, 1 - shadowWeight - highlightWeight, highlightWeight]
            for (zone, weight) in zip(grading, weights) {
                c.r += weight * (zone.offset.r + zone.luminance)
                c.g += weight * (zone.offset.g + zone.luminance)
                c.b += weight * (zone.offset.b + zone.luminance)
            }
        }
        return c.clamped
    }

    /// Bakes the transform into a colour cube: `size`³ RGBA float entries with
    /// red varying fastest, the layout Core Image's colour-cube filter expects.
    public func cube(size: Int = 32) -> [Float] {
        ColorTransform.makeCube(size: size) { self.apply($0) }
    }

    static func makeCube(size: Int, _ function: (RGB) -> RGB) -> [Float] {
        var data = [Float](repeating: 1, count: size * size * size * 4)
        let scale = 1 / Float(size - 1)
        var offset = 0
        for blue in 0..<size {
            for green in 0..<size {
                for red in 0..<size {
                    let result = function(RGB(Float(red) * scale, Float(green) * scale, Float(blue) * scale))
                    data[offset] = result.r
                    data[offset + 1] = result.g
                    data[offset + 2] = result.b
                    offset += 4
                }
            }
        }
        return data
    }
}
