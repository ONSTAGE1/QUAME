import Foundation

/// Identifies one retouching control, e.g. `portrait.skinSmoothing`.
public struct RetouchID: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public extension RetouchID {
    // Portrait
    static let skinSmoothing = RetouchID("portrait.skinSmoothing")
    static let blemishRemoval = RetouchID("portrait.blemishRemoval")
    static let underEye = RetouchID("portrait.underEye")
    static let shineReduction = RetouchID("portrait.shineReduction")
    static let eyeEnhancement = RetouchID("portrait.eyeEnhancement")
    static let teethWhitening = RetouchID("portrait.teethWhitening")
    static let lipEnhancement = RetouchID("portrait.lipEnhancement")
    static let skinTone = RetouchID("portrait.skinTone")
    static let faceDetail = RetouchID("portrait.faceDetail")
    // Hair
    static let flyawayRemoval = RetouchID("hair.flyawayRemoval")
    static let flyawayReach = RetouchID("hair.flyawayReach")
    static let eyebrowStrays = RetouchID("hair.eyebrowStrays")
    static let facialHair = RetouchID("hair.facialHair")
    // Fabric
    static let wrinkleReduction = RetouchID("fabric.wrinkleReduction")
    static let foldSize = RetouchID("fabric.foldSize")
    // Magic Studio
    static let dustRemoval = RetouchID("magic.dustRemoval")
    static let backgroundBlur = RetouchID("magic.backgroundBlur")
    static let subjectLight = RetouchID("magic.subjectLight")
}

public struct RetouchDescriptor: Identifiable, Sendable {
    public let id: RetouchID
    public let name: String
    public let range: ClosedRange<Double>
    public let defaultValue: Double
    public let help: String
}

/// The catalogue of retouching controls, grouped by workspace.
public enum Retouching {
    private static func make(_ id: RetouchID, _ name: String, _ help: String,
                             _ range: ClosedRange<Double> = 0...100, _ defaultValue: Double = 0) -> RetouchDescriptor {
        RetouchDescriptor(id: id, name: name, range: range, defaultValue: defaultValue, help: help)
    }

    public static let portrait: [RetouchDescriptor] = [
        make(.skinSmoothing, "Skin Smoothing", "Evens blotchy skin while keeping pores and fine texture."),
        make(.blemishRemoval, "Blemish Removal", "Fades small dark spots on the skin."),
        make(.underEye, "Under-Eye", "Lightens the area under the eyes."),
        make(.shineReduction, "Shine Reduction", "Tames bright, shiny patches of skin."),
        make(.eyeEnhancement, "Eye Enhancement", "Adds brightness and definition to the eyes."),
        make(.teethWhitening, "Teeth Whitening", "Reduces yellow and brightens teeth."),
        make(.lipEnhancement, "Lip Enhancement", "Adds colour and definition to the lips."),
        make(.skinTone, "Skin Tone", "Reduces redness for a more even skin tone."),
        make(.faceDetail, "Facial Detail", "Sharpens fine detail across the face."),
    ]
    /// Automatic flyaway removal. On by default: strands are found only on
    /// smooth backdrop (grain alone is left untouched) and rebuilt by copying
    /// the real backdrop beside them. Setting the environment variable
    /// `ROSINA_FLYAWAY=0` switches it off (sliders hidden, saved values ignored).
    public static var automaticFlyawayRemovalEnabled: Bool {
        ProcessInfo.processInfo.environment["ROSINA_FLYAWAY"] != "0"
    }

    public static var hair: [RetouchDescriptor] {
        automaticFlyawayRemovalEnabled
            ? hairControls
            : hairControls.filter { $0.id != .flyawayRemoval && $0.id != .flyawayReach }
    }
    private static let hairControls: [RetouchDescriptor] = [
        make(.flyawayRemoval, "Flyaway Removal", "Removes stray hairs that cross the background around the head and rebuilds the background behind them. Braids, locs and curls are left alone."),
        make(.flyawayReach, "Reach", "How far outside the hair outline to clean.", 10...100, 40),
        make(.eyebrowStrays, "Eyebrow Strays", "Removes stray hairs just outside the eyebrows."),
        make(.facialHair, "Fine Facial Hair", "Fades fine hairs on the skin."),
    ]
    public static let fabric: [RetouchDescriptor] = [
        make(.wrinkleReduction, "Wrinkle Straightening", "Straightens creases and folds in clothing. Colour, weave, stitching, prints and seams stay as they are."),
        make(.foldSize, "Fold Size", "The size of crease to flatten: small wrinkles to broad folds.", 10...100, 40),
    ]
    public static let magic: [RetouchDescriptor] = [
        make(.dustRemoval, "Dust Removal", "Removes small dark specks. Best on skies and plain backdrops."),
        make(.backgroundBlur, "Background Blur", "Blurs everything except the detected subject."),
        make(.subjectLight, "Subject Light", "Brightens (or darkens) the detected subject.", -100...100),
    ]

    public static let all = portrait + hairControls + fabric + magic
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    public static func descriptor(_ id: RetouchID) -> RetouchDescriptor? { byID[id] }
    public static func defaultValue(_ id: RetouchID) -> Double { byID[id]?.defaultValue ?? 0 }
}

/// A painted stroke. Coordinates are normalised to the unrotated, uncropped
/// photograph (origin top-left), so strokes stay attached to image content.
public struct BrushStroke: Codable, Equatable, Sendable {
    public var points: [CurvePoint]
    /// Brush radius as a fraction of the photograph's longest edge.
    public var radius: Double
    public init(points: [CurvePoint], radius: Double) {
        self.points = points
        self.radius = radius
    }
}

/// What a set of brush strokes does.
public enum BrushLayer: String, CaseIterable, Codable, Sendable {
    /// Removes only thin strands under the brush (stray hairs).
    case hairAssisted
    /// Replaces everything under the brush with reconstructed background.
    case hairManual
    /// Limits fabric correction to the painted areas.
    case fabricArea
    /// Removes whatever is under the brush and fills it from the surroundings.
    case objectRemoval

    public var displayName: String {
        switch self {
        case .hairAssisted: return "Assisted Hair Brush"
        case .hairManual: return "Manual Removal Brush"
        case .fabricArea: return "Fabric Area Brush"
        case .objectRemoval: return "Object Removal Brush"
        }
    }
}

public enum BackgroundKind: String, CaseIterable, Codable, Sendable {
    case original, transparent, color, image

    public var displayName: String {
        switch self {
        case .original: return "Original"
        case .transparent: return "Remove (Transparent)"
        case .color: return "Solid Colour"
        case .image: return "Replace with Image"
        }
    }
}

public struct BackgroundStyle: Codable, Equatable, Sendable {
    public var kind = BackgroundKind.original
    public var red = 1.0
    public var green = 1.0
    public var blue = 1.0
    public var imagePath = ""
    public init() {}
}

/// All retouching applied to one photograph. Part of `EditSettings`, so it is
/// non-destructive, undoable and saved with the photograph's other edits.
public struct RetouchSettings: Codable, Equatable, Sendable {
    public var values: [String: Double] = [:]
    public var strokes: [String: [BrushStroke]] = [:]
    public var background = BackgroundStyle()

    public init() {}

    public subscript(id: RetouchID) -> Double {
        get { values[id.rawValue] ?? Retouching.defaultValue(id) }
        set {
            if newValue == Retouching.defaultValue(id) {
                values.removeValue(forKey: id.rawValue)
            } else {
                values[id.rawValue] = newValue
            }
        }
    }

    public subscript(layer: BrushLayer) -> [BrushStroke] {
        get { strokes[layer.rawValue] ?? [] }
        set {
            if newValue.isEmpty { strokes.removeValue(forKey: layer.rawValue) } else { strokes[layer.rawValue] = newValue }
        }
    }

    public var isDefault: Bool { self == RetouchSettings() }

    /// `true` when any control in the list is away from "off".
    public func isActive(_ descriptors: [RetouchDescriptor], offValue: Double = 0) -> Bool {
        descriptors.contains { self[$0.id] != offValue && $0.range.lowerBound <= offValue }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        values = try container.decodeIfPresent([String: Double].self, forKey: .values) ?? [:]
        strokes = try container.decodeIfPresent([String: [BrushStroke]].self, forKey: .strokes) ?? [:]
        background = try container.decodeIfPresent(BackgroundStyle.self, forKey: .background) ?? BackgroundStyle()
    }
}
