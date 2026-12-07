import Foundation

/// Describes one slider: its name, range, default and display precision.
public struct AdjustmentDescriptor: Identifiable, Sendable {
    public let id: AdjustmentID
    public let name: String
    public let range: ClosedRange<Double>
    public let defaultValue: Double
    public let fractionDigits: Int
}

public enum HSLBand: String, CaseIterable, Sendable {
    case red, orange, yellow, green, aqua, blue, purple, magenta

    public var displayName: String { rawValue.capitalized }

    /// Centre hue of the band in degrees.
    public var centerHue: Double {
        switch self {
        case .red: return 0
        case .orange: return 30
        case .yellow: return 60
        case .green: return 120
        case .aqua: return 180
        case .blue: return 240
        case .purple: return 280
        case .magenta: return 320
        }
    }
}

public enum HSLComponent: String, CaseIterable, Sendable {
    case hue, saturation, luminance
    public var displayName: String { rawValue.capitalized }
}

public enum GradingZone: String, CaseIterable, Sendable {
    case shadows, midtones, highlights
    public var displayName: String { rawValue.capitalized }
}

public enum Primary: String, CaseIterable, Sendable {
    case red, green, blue
    public var displayName: String { rawValue.capitalized }
}

public extension AdjustmentID {
    // Basic
    static let exposure = AdjustmentID("exposure")
    static let contrast = AdjustmentID("contrast")
    static let highlights = AdjustmentID("highlights")
    static let shadows = AdjustmentID("shadows")
    static let whites = AdjustmentID("whites")
    static let blacks = AdjustmentID("blacks")
    static let temperature = AdjustmentID("temperature")
    static let tint = AdjustmentID("tint")
    static let vibrance = AdjustmentID("vibrance")
    static let saturation = AdjustmentID("saturation")
    // Detail
    static let sharpening = AdjustmentID("sharpening")
    static let sharpenRadius = AdjustmentID("sharpenRadius")
    static let noiseReduction = AdjustmentID("noiseReduction")
    static let texture = AdjustmentID("texture")
    static let clarity = AdjustmentID("clarity")
    static let dehaze = AdjustmentID("dehaze")
    static let grain = AdjustmentID("grain")
    // Optics and geometry
    static let vignette = AdjustmentID("vignette")
    static let vignetteMidpoint = AdjustmentID("vignetteMidpoint")
    static let straighten = AdjustmentID("straighten")
    static let perspectiveVertical = AdjustmentID("perspectiveVertical")
    static let perspectiveHorizontal = AdjustmentID("perspectiveHorizontal")
    // Colour grading
    static let gradingBalance = AdjustmentID("grading.balance")
    // Lens corrections (applied before everything else, to the whole frame)
    static let lensDistortion = AdjustmentID("lens.distortion")
    static let lensVignetting = AdjustmentID("lens.vignetting")
    static let lensVignettingMidpoint = AdjustmentID("lens.vignettingMidpoint")
    static let fringeRedCyan = AdjustmentID("lens.fringeRedCyan")
    static let fringeBlueYellow = AdjustmentID("lens.fringeBlueYellow")

    static func hsl(_ band: HSLBand, _ component: HSLComponent) -> AdjustmentID {
        AdjustmentID("hsl.\(band.rawValue).\(component.rawValue)")
    }
    static func gradingHue(_ zone: GradingZone) -> AdjustmentID { AdjustmentID("grading.\(zone.rawValue).hue") }
    static func gradingSaturation(_ zone: GradingZone) -> AdjustmentID { AdjustmentID("grading.\(zone.rawValue).saturation") }
    static func gradingLuminance(_ zone: GradingZone) -> AdjustmentID { AdjustmentID("grading.\(zone.rawValue).luminance") }
    static func calibrationHue(_ primary: Primary) -> AdjustmentID { AdjustmentID("calibration.\(primary.rawValue).hue") }
    static func calibrationSaturation(_ primary: Primary) -> AdjustmentID { AdjustmentID("calibration.\(primary.rawValue).saturation") }
    /// Channel mixer: how much of `input` contributes to `output`, in percent.
    static func mixer(output: Primary, input: Primary) -> AdjustmentID {
        AdjustmentID("mixer.\(output.rawValue).\(input.rawValue)")
    }
}

/// The catalogue of every scalar adjustment Rosina knows.
public enum Adjustments {
    private static func make(_ id: AdjustmentID, _ name: String, _ range: ClosedRange<Double> = -100...100,
                             _ defaultValue: Double = 0, digits: Int = 0) -> AdjustmentDescriptor {
        AdjustmentDescriptor(id: id, name: name, range: range, defaultValue: defaultValue, fractionDigits: digits)
    }

    public static let basicTone: [AdjustmentDescriptor] = [
        make(.exposure, "Exposure", -5...5, digits: 2),
        make(.contrast, "Contrast"), make(.highlights, "Highlights"), make(.shadows, "Shadows"),
        make(.whites, "Whites"), make(.blacks, "Blacks"),
    ]
    public static let whiteBalance: [AdjustmentDescriptor] = [
        make(.temperature, "Temperature"), make(.tint, "Tint"),
    ]
    public static let presence: [AdjustmentDescriptor] = [
        make(.vibrance, "Vibrance"), make(.saturation, "Saturation"),
    ]
    public static let detail: [AdjustmentDescriptor] = [
        make(.sharpening, "Sharpening", 0...150), make(.sharpenRadius, "Radius", 0.5...3, 1, digits: 1),
        make(.noiseReduction, "Noise Reduction", 0...100),
        make(.texture, "Texture"), make(.clarity, "Clarity"), make(.dehaze, "Dehaze"),
        make(.grain, "Grain", 0...100),
    ]
    public static let optics: [AdjustmentDescriptor] = [
        make(.vignette, "Vignetting"), make(.vignetteMidpoint, "Midpoint", 0...100, 50),
    ]
    public static let lens: [AdjustmentDescriptor] = [
        make(.lensDistortion, "Distortion"), make(.lensVignetting, "Lens Vignetting"),
        make(.lensVignettingMidpoint, "Midpoint", 0...100, 50),
        make(.fringeRedCyan, "Red / Cyan Fringe"), make(.fringeBlueYellow, "Blue / Yellow Fringe"),
    ]
    public static let geometry: [AdjustmentDescriptor] = [
        make(.straighten, "Straighten", -45...45, digits: 1),
        make(.perspectiveVertical, "Vertical"), make(.perspectiveHorizontal, "Horizontal"),
    ]

    public static func hsl(_ component: HSLComponent) -> [AdjustmentDescriptor] {
        HSLBand.allCases.map { make(.hsl($0, component), $0.displayName) }
    }

    public static func grading(_ zone: GradingZone) -> [AdjustmentDescriptor] {
        [make(.gradingHue(zone), "Hue", 0...360), make(.gradingSaturation(zone), "Saturation", 0...100),
         make(.gradingLuminance(zone), "Luminance")]
    }
    public static let gradingBalance = make(.gradingBalance, "Balance")

    public static func calibration(_ primary: Primary) -> [AdjustmentDescriptor] {
        [make(.calibrationHue(primary), "\(primary.displayName) Hue"),
         make(.calibrationSaturation(primary), "\(primary.displayName) Saturation")]
    }

    public static func mixer(output: Primary) -> [AdjustmentDescriptor] {
        Primary.allCases.map { input in
            make(.mixer(output: output, input: input), input.displayName, -200...200, output == input ? 100 : 0)
        }
    }

    /// Adjustments that can be applied locally inside a mask.
    public static let local: [AdjustmentDescriptor] = [
        make(.exposure, "Exposure", -4...4, digits: 2),
        make(.contrast, "Contrast"), make(.highlights, "Highlights"), make(.shadows, "Shadows"),
        make(.temperature, "Temperature"), make(.tint, "Tint"), make(.saturation, "Saturation"),
    ]

    public static let all: [AdjustmentDescriptor] = {
        var list = basicTone + whiteBalance + presence + detail + optics + lens + geometry
        for component in HSLComponent.allCases { list += hsl(component) }
        for zone in GradingZone.allCases { list += grading(zone) }
        list.append(gradingBalance)
        for primary in Primary.allCases { list += calibration(primary) + mixer(output: primary) }
        return list
    }()

    private static let byID: [AdjustmentID: AdjustmentDescriptor] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func descriptor(_ id: AdjustmentID) -> AdjustmentDescriptor? { byID[id] }
    public static func defaultValue(_ id: AdjustmentID) -> Double { byID[id]?.defaultValue ?? 0 }
}
