import Foundation

/// Parts of an edit that can be copied, pasted or synchronised to other
/// photographs one at a time.
public enum SettingsGroup: String, CaseIterable, Codable, Sendable {
    case whiteBalance, basicTone, presence, toneCurve, hsl, colorMixer, colorGrading, calibration, profile
    case detail, effects, lensCorrections, geometry, masks, spotRemoval, retouching, retouchBrushes

    public var displayName: String {
        switch self {
        case .whiteBalance: return "White Balance"
        case .basicTone: return "Basic Tone"
        case .presence: return "Presence"
        case .toneCurve: return "Tone Curve"
        case .hsl: return "HSL"
        case .colorMixer: return "RGB Mixer"
        case .colorGrading: return "Colour Grading"
        case .calibration: return "Calibration"
        case .profile: return "Profile"
        case .detail: return "Sharpening & Noise Reduction"
        case .effects: return "Vignetting & Grain"
        case .lensCorrections: return "Lens Corrections"
        case .spotRemoval: return "Spot Removal"
        case .geometry: return "Crop, Rotation & Geometry"
        case .masks: return "Masks"
        case .retouching: return "Retouching Strengths"
        case .retouchBrushes: return "Retouching Brush Strokes"
        }
    }

    /// Groups selected by default: everything that does not depend on where
    /// things are in one particular frame.
    public static let defaultSelection: Set<SettingsGroup> = Set(allCases).subtracting([.geometry, .masks, .spotRemoval, .retouchBrushes])

    /// The group a scalar adjustment belongs to.
    public static func group(of id: AdjustmentID) -> SettingsGroup {
        let key = id.rawValue
        if key.hasPrefix("hsl.") { return .hsl }
        if key.hasPrefix("mixer.") { return .colorMixer }
        if key.hasPrefix("grading.") { return .colorGrading }
        if key.hasPrefix("calibration.") { return .calibration }
        if key.hasPrefix("lens.") { return .lensCorrections }
        switch id {
        case .temperature, .tint: return .whiteBalance
        case .exposure, .contrast, .highlights, .shadows, .whites, .blacks: return .basicTone
        case .vibrance, .saturation, .texture, .clarity, .dehaze: return .presence
        case .sharpening, .sharpenRadius, .noiseReduction: return .detail
        case .vignette, .vignetteMidpoint, .grain: return .effects
        case .straighten, .perspectiveVertical, .perspectiveHorizontal: return .geometry
        default: return .basicTone
        }
    }
}

public extension EditSettings {
    /// These settings with the chosen groups replaced by `source`'s.
    /// Everything outside those groups is left as it was.
    func applying(_ groups: Set<SettingsGroup>, from source: EditSettings) -> EditSettings {
        var result = self
        for descriptor in Adjustments.all where groups.contains(SettingsGroup.group(of: descriptor.id)) {
            result[descriptor.id] = source[descriptor.id]
        }
        if groups.contains(.toneCurve) { result.curves = source.curves }
        if groups.contains(.profile) { result.profile = source.profile }
        if groups.contains(.geometry) {
            result.crop = source.crop
            result.cropAspect = source.cropAspect
            result.quarterTurns = source.quarterTurns
            result.flipHorizontal = source.flipHorizontal
            result.flipVertical = source.flipVertical
        }
        if groups.contains(.masks) {
            // Copies get their own identity, so masks never share an id across photographs.
            result.masks = source.masks.map { mask in
                var copy = mask
                copy.id = UUID()
                return copy
            }
        }
        if groups.contains(.retouching) {
            result.retouch.values = source.retouch.values
            result.retouch.background = source.retouch.background
        }
        if groups.contains(.retouchBrushes) { result.retouch.strokes = source.retouch.strokes }
        if groups.contains(.spotRemoval) {
            result.spots = source.spots.map { spot in
                var copy = spot
                copy.id = UUID()
                return copy
            }
        }
        return result
    }
}
