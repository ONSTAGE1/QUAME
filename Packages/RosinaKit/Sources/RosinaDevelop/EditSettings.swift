import Foundation

/// Identifies one scalar adjustment, e.g. `exposure` or `hsl.red.hue`.
public struct AdjustmentID: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

/// A point on a tone curve; both axes run 0...1.
public struct CurvePoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public enum CurveChannel: String, CaseIterable, Codable, Sendable {
    case master, red, green, blue
}

/// Tone curves. An empty point list means the identity curve.
public struct ToneCurves: Codable, Equatable, Sendable {
    public var master: [CurvePoint] = []
    public var red: [CurvePoint] = []
    public var green: [CurvePoint] = []
    public var blue: [CurvePoint] = []
    public init() {}

    public subscript(channel: CurveChannel) -> [CurvePoint] {
        get {
            switch channel {
            case .master: return master
            case .red: return red
            case .green: return green
            case .blue: return blue
            }
        }
        set {
            switch channel {
            case .master: master = newValue
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }

    public var isIdentity: Bool { master.isEmpty && red.isEmpty && green.isEmpty && blue.isEmpty }
}

/// A crop rectangle in normalised coordinates (origin top-left, 0...1),
/// relative to the image after rotation, perspective and straightening.
public struct CropRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public static let full = CropRect(x: 0, y: 0, width: 1, height: 1)
    public var isFull: Bool { self == .full }

    /// Clamped so the rectangle stays inside the image and never collapses.
    public var clamped: CropRect {
        let w = min(max(width, 0.02), 1)
        let h = min(max(height, 0.02), 1)
        return CropRect(x: min(max(x, 0), 1 - w), y: min(max(y, 0), 1 - h), width: w, height: h)
    }
}

/// Built-in colour renderings applied before the user's adjustments.
public enum ColorProfile: String, CaseIterable, Codable, Sendable {
    case standard, neutral, vivid, portrait, monochrome

    public var displayName: String {
        switch self {
        case .standard: return "Rosina Standard"
        case .neutral: return "Rosina Neutral"
        case .vivid: return "Rosina Vivid"
        case .portrait: return "Rosina Portrait"
        case .monochrome: return "Rosina Monochrome"
        }
    }
}

public enum MaskKind: String, CaseIterable, Codable, Sendable {
    case linearGradient, radialGradient, luminanceRange, colorRange, subject, background, people, brush

    public var displayName: String {
        switch self {
        case .linearGradient: return "Linear Gradient"
        case .radialGradient: return "Radial Gradient"
        case .luminanceRange: return "Luminance Range"
        case .colorRange: return "Colour Range"
        case .subject: return "Select Subject"
        case .background: return "Select Background"
        case .people: return "Select People"
        case .brush: return "Brush"
        }
    }

    /// Kind-specific shape parameters, with their ranges and defaults.
    public var parameters: [MaskParameter] {
        switch self {
        case .linearGradient:
            return [.init("centerX", "Position X", 0...1, 0.5), .init("centerY", "Position Y", 0...1, 0.4),
                    .init("angle", "Angle", -180...180, 0), .init("feather", "Feather", 0.01...1, 0.3)]
        case .radialGradient:
            return [.init("centerX", "Centre X", 0...1, 0.5), .init("centerY", "Centre Y", 0...1, 0.5),
                    .init("radius", "Radius", 0.02...1.5, 0.4), .init("feather", "Feather", 0...1, 0.5)]
        case .luminanceRange:
            return [.init("low", "Darkest", 0...1, 0.6), .init("high", "Brightest", 0...1, 1),
                    .init("smoothness", "Smoothness", 0.01...0.5, 0.1)]
        case .colorRange:
            return [.init("hue", "Hue", 0...360, 210), .init("width", "Range", 5...180, 40),
                    .init("minSaturation", "Min Saturation", 0...1, 0.15)]
        case .brush:
            return [.init("feather", "Feather", 0...1, 0.4)]
        case .subject, .background, .people:
            return []
        }
    }
}

public struct MaskParameter: Sendable {
    public let key: String
    public let name: String
    public let range: ClosedRange<Double>
    public let defaultValue: Double
    init(_ key: String, _ name: String, _ range: ClosedRange<Double>, _ defaultValue: Double) {
        self.key = key; self.name = name; self.range = range; self.defaultValue = defaultValue
    }
}

/// A local adjustment: a mask plus the adjustments applied inside it.
public struct Mask: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: MaskKind
    public var isEnabled: Bool
    public var isInverted: Bool
    /// Shape parameters (see `MaskKind.parameters`); missing keys use defaults.
    public var parameters: [String: Double]
    /// Local adjustment values keyed by `AdjustmentID.rawValue`.
    public var adjustments: [String: Double]
    /// For a brush mask: painted strokes, in the photograph's own (unrotated,
    /// uncropped) coordinates.
    public var strokes: [BrushStroke] = []
    /// For a brush mask: strokes that erase from the painted area.
    public var eraseStrokes: [BrushStroke] = []

    public init(kind: MaskKind, name: String? = nil) {
        self.id = UUID()
        self.name = name ?? kind.displayName
        self.kind = kind
        self.isEnabled = true
        self.isInverted = false
        self.parameters = [:]
        self.adjustments = [:]
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, isEnabled, isInverted, parameters, adjustments, strokes, eraseStrokes
    }

    // Masks saved before brush masks existed have no stroke keys.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(MaskKind.self, forKey: .kind)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        isInverted = try c.decodeIfPresent(Bool.self, forKey: .isInverted) ?? false
        parameters = try c.decodeIfPresent([String: Double].self, forKey: .parameters) ?? [:]
        adjustments = try c.decodeIfPresent([String: Double].self, forKey: .adjustments) ?? [:]
        strokes = try c.decodeIfPresent([BrushStroke].self, forKey: .strokes) ?? []
        eraseStrokes = try c.decodeIfPresent([BrushStroke].self, forKey: .eraseStrokes) ?? []
    }

    /// Shapes for a brush mask: painted strokes, then erasing strokes.
    public var brushShapes: [MaskShape] {
        func points(_ stroke: BrushStroke) -> [MaskMath.Point] { stroke.points.map { MaskMath.Point(x: $0.x, y: $0.y) } }
        return strokes.map { .stroke(points($0), radius: $0.radius) }
            + eraseStrokes.map { .eraseStroke(points($0), radius: $0.radius) }
    }

    public func parameter(_ key: String) -> Double {
        if let value = parameters[key] { return value }
        return kind.parameters.first { $0.key == key }?.defaultValue ?? 0
    }

    /// The local adjustments expressed as edit settings, for the colour engine.
    public var adjustmentSettings: EditSettings {
        var settings = EditSettings()
        settings.values = adjustments
        return settings
    }
}

/// Every non-destructive edit made to one photograph. Stored in the
/// catalogue as JSON; the original file is never touched.
public struct EditSettings: Codable, Equatable, Sendable {
    /// Scalar adjustments that differ from their defaults, keyed by `AdjustmentID.rawValue`.
    public var values: [String: Double] = [:]
    public var curves = ToneCurves()
    public var crop = CropRect.full
    /// Identifier of the chosen aspect ratio ("free", "original", "1:1", ...).
    public var cropAspect = "free"
    /// Clockwise quarter turns, 0...3.
    public var quarterTurns = 0
    public var flipHorizontal = false
    public var flipVertical = false
    public var profile = ColorProfile.standard
    public var masks: [Mask] = []
    /// Portrait, hair, fabric and Magic Studio retouching.
    public var retouch = RetouchSettings()
    /// Spot removal (heal and clone).
    public var spots: [Spot] = []

    public init() {}

    public subscript(id: AdjustmentID) -> Double {
        get { values[id.rawValue] ?? Adjustments.defaultValue(id) }
        set {
            if newValue == Adjustments.defaultValue(id) {
                values.removeValue(forKey: id.rawValue)
            } else {
                values[id.rawValue] = newValue
            }
        }
    }

    public var isDefault: Bool { self == EditSettings() }

    // Decoding tolerates missing keys so settings saved by an older Rosina
    // still load after new adjustments are added.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        values = try container.decodeIfPresent([String: Double].self, forKey: .values) ?? [:]
        curves = try container.decodeIfPresent(ToneCurves.self, forKey: .curves) ?? ToneCurves()
        crop = try container.decodeIfPresent(CropRect.self, forKey: .crop) ?? .full
        cropAspect = try container.decodeIfPresent(String.self, forKey: .cropAspect) ?? "free"
        quarterTurns = try container.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0
        flipHorizontal = try container.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        flipVertical = try container.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        profile = try container.decodeIfPresent(ColorProfile.self, forKey: .profile) ?? .standard
        masks = try container.decodeIfPresent([Mask].self, forKey: .masks) ?? []
        retouch = try container.decodeIfPresent(RetouchSettings.self, forKey: .retouch) ?? RetouchSettings()
        spots = try container.decodeIfPresent([Spot].self, forKey: .spots) ?? []
    }
}
