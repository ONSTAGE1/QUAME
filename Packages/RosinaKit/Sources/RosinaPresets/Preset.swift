import Foundation
import RosinaDevelop

public enum PresetCategory: String, CaseIterable, Codable, Sendable {
    case portrait, fashion, wedding, commercial, editorial, studio, lifestyle, film

    public var displayName: String {
        self == .film ? "Film Looks" : rawValue.capitalized
    }
}

/// What a preset stores: colour, tone and detail settings. Crop, rotation,
/// masks and retouching belong to an individual photograph and are never
/// part of a preset.
public struct PresetContent: Codable, Equatable, Sendable {
    public var values: [String: Double] = [:]
    public var curves: ToneCurves?
    public var profile: ColorProfile?

    public init(values: [String: Double] = [:], curves: ToneCurves? = nil, profile: ColorProfile? = nil) {
        self.values = values
        self.curves = curves
        self.profile = profile
    }
}

public struct Preset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var category: PresetCategory
    public var content: PresetContent
    public var isBuiltIn: Bool
    /// When set, this preset is the editing profile for that camera model.
    public var cameraModel: String?

    public init(name: String, category: PresetCategory, content: PresetContent, isBuiltIn: Bool = false,
                cameraModel: String? = nil, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.category = category
        self.content = content
        self.isBuiltIn = isBuiltIn
        self.cameraModel = cameraModel
    }

    /// Adjustments a preset never carries, because they depend on the framing
    /// of one particular photograph.
    static let excluded: Set<String> = [
        AdjustmentID.straighten.rawValue, AdjustmentID.perspectiveVertical.rawValue,
        AdjustmentID.perspectiveHorizontal.rawValue,
    ]

    /// Captures the colour, tone and detail settings of an edit.
    public static func capture(_ settings: EditSettings, name: String, category: PresetCategory) -> Preset {
        let values = settings.values.filter { !excluded.contains($0.key) }
        return Preset(name: name, category: category,
                      content: PresetContent(values: values,
                                             curves: settings.curves.isIdentity ? nil : settings.curves,
                                             profile: settings.profile == .standard ? nil : settings.profile))
    }

    /// Applies the preset at a strength of 0 (no effect) ... 1 (as saved);
    /// values above 1 exaggerate it. Settings the preset does not mention
    /// are left as they are.
    public func apply(to settings: inout EditSettings, strength: Double = 1) {
        guard strength > 0 else { return }
        for (key, value) in content.values where !Preset.excluded.contains(key) {
            let id = AdjustmentID(key)
            guard let descriptor = Adjustments.descriptor(id) else { continue }
            // A hue is a position on the colour wheel, not an amount: keep it as saved.
            let scaled = key.hasPrefix("grading.") && key.hasSuffix(".hue")
                ? value
                : descriptor.defaultValue + (value - descriptor.defaultValue) * strength
            settings[id] = min(max(scaled, descriptor.range.lowerBound), descriptor.range.upperBound)
        }
        if let curves = content.curves {
            for channel in CurveChannel.allCases {
                settings.curves[channel] = curves[channel].map {
                    CurvePoint(x: $0.x, y: min(max($0.x + ($0.y - $0.x) * strength, 0), 1))
                }
            }
        }
        if let profile = content.profile { settings.profile = profile }
    }
}

/// The user's presets, stored as one JSON file, together with the built-in ones.
public struct PresetLibrary: Sendable {
    public private(set) var userPresets: [Preset]
    public let fileURL: URL?

    /// Loads the library; a missing or unreadable file gives an empty library.
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([Preset].self, from: data) {
            userPresets = saved
        } else {
            userPresets = []
        }
    }

    public var all: [Preset] { BuiltInPresets.all + userPresets }

    public func presets(in category: PresetCategory) -> [Preset] {
        all.filter { $0.category == category }
    }

    /// The editing profile assigned to a camera model, if any.
    public func cameraProfile(for cameraModel: String?) -> Preset? {
        guard let cameraModel, !cameraModel.isEmpty else { return nil }
        return userPresets.first { $0.cameraModel == cameraModel }
    }

    private func save() throws {
        guard let fileURL else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(userPresets).write(to: fileURL, options: .atomic)
    }

    public mutating func add(_ preset: Preset) throws {
        var copy = preset
        copy.isBuiltIn = false
        if userPresets.contains(where: { $0.id == copy.id }) || BuiltInPresets.all.contains(where: { $0.id == copy.id }) {
            copy.id = UUID()
        }
        userPresets.append(copy)
        try save()
    }

    public mutating func remove(id: UUID) throws {
        userPresets.removeAll { $0.id == id }
        try save()
    }

    /// Makes a user preset the profile for a camera model (or clears it with
    /// `nil`). A camera has at most one profile.
    public mutating func setCameraModel(_ cameraModel: String?, forPresetID id: UUID) throws {
        guard let index = userPresets.firstIndex(where: { $0.id == id }) else { return }
        if let cameraModel {
            for other in userPresets.indices where userPresets[other].cameraModel == cameraModel {
                userPresets[other].cameraModel = nil
            }
        }
        userPresets[index].cameraModel = cameraModel
        try save()
    }

    // MARK: Sharing

    /// A Rosina preset file (`.rosinapreset`): JSON, readable by any Rosina.
    public static func exportData(_ preset: Preset) throws -> Data {
        var copy = preset
        copy.isBuiltIn = false
        copy.cameraModel = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(copy)
    }

    public static func importPreset(from data: Data) throws -> Preset {
        var preset = try JSONDecoder().decode(Preset.self, from: data)
        preset.id = UUID()
        preset.isBuiltIn = false
        // Drop anything this version of Rosina does not know.
        preset.content.values = preset.content.values.filter {
            Adjustments.descriptor(AdjustmentID($0.key)) != nil && !Preset.excluded.contains($0.key)
        }
        return preset
    }
}

/// The presets that ship with Rosina, two per category.
public enum BuiltInPresets {
    private static func preset(_ index: Int, _ name: String, _ category: PresetCategory,
                               _ values: [AdjustmentID: Double], curve: [CurvePoint]? = nil,
                               profile: ColorProfile? = nil) -> Preset {
        var curves: ToneCurves?
        if let curve {
            var c = ToneCurves()
            c.master = curve
            curves = c
        }
        // Stable identifiers so a built-in preset is the same preset on every launch.
        let id = UUID(uuidString: String(format: "51A0E000-0000-4000-8000-%012d", index)) ?? UUID()
        let stored = Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
        return Preset(name: name, category: category,
                      content: PresetContent(values: stored, curves: curves, profile: profile),
                      isBuiltIn: true, id: id)
    }

    private static let fade = [CurvePoint(x: 0, y: 0.06), CurvePoint(x: 0.25, y: 0.24), CurvePoint(x: 0.75, y: 0.78),
                               CurvePoint(x: 1, y: 0.96)]
    private static let punch = [CurvePoint(x: 0.25, y: 0.2), CurvePoint(x: 0.75, y: 0.82)]

    public static let all: [Preset] = [
        preset(1, "Natural Skin", .portrait, [.contrast: 8, .highlights: -25, .shadows: 18, .vibrance: 10,
                                              .hsl(.orange, .luminance): 8, .hsl(.red, .saturation): -8, .clarity: -6],
               profile: .portrait),
        preset(2, "Warm Glow", .portrait, [.temperature: 14, .tint: 3, .highlights: -20, .shadows: 22, .vibrance: 14,
                                           .gradingHue(.highlights): 42, .gradingSaturation(.highlights): 12]),
        preset(3, "Luxury Editorial", .fashion, [.contrast: 26, .highlights: -30, .shadows: -8, .blacks: -12,
                                                .vibrance: -8, .saturation: -6, .clarity: 12,
                                                .gradingHue(.shadows): 215, .gradingSaturation(.shadows): 14,
                                                .gradingHue(.highlights): 40, .gradingSaturation(.highlights): 10],
               curve: punch),
        preset(4, "High Gloss", .fashion, [.contrast: 18, .whites: 14, .blacks: -10, .vibrance: 22, .clarity: 10,
                                          .sharpening: 45], profile: .vivid),
        preset(5, "Soft & Airy", .wedding, [.exposure: 0.3, .contrast: -10, .highlights: -35, .shadows: 35, .whites: 10,
                                           .blacks: 12, .vibrance: 8, .temperature: 6, .clarity: -8]),
        preset(6, "Classic Romance", .wedding, [.contrast: 10, .highlights: -28, .shadows: 20, .saturation: -8,
                                               .temperature: 8, .gradingHue(.shadows): 30,
                                               .gradingSaturation(.shadows): 8], curve: fade),
        preset(7, "Clean Commercial", .commercial, [.contrast: 12, .highlights: -15, .shadows: 12, .whites: 8,
                                                   .vibrance: 12, .clarity: 8, .sharpening: 50]),
        preset(8, "Bright Product", .commercial, [.exposure: 0.25, .contrast: 14, .whites: 18, .shadows: 20,
                                                 .saturation: 6, .texture: 12, .sharpening: 55]),
        preset(9, "Moody Editorial", .editorial, [.exposure: -0.2, .contrast: 22, .highlights: -40, .shadows: -14,
                                                 .blacks: -8, .saturation: -18, .clarity: 14, .vignette: -28,
                                                 .gradingHue(.shadows): 200, .gradingSaturation(.shadows): 18]),
        preset(10, "Editorial Monochrome", .editorial, [.contrast: 30, .highlights: -20, .shadows: 10, .blacks: -14,
                                                       .clarity: 16, .grain: 22], curve: punch, profile: .monochrome),
        preset(11, "Studio Neutral", .studio, [.contrast: 6, .highlights: -10, .shadows: 8, .sharpening: 40],
               profile: .neutral),
        preset(12, "Studio Contrast", .studio, [.contrast: 24, .whites: 10, .blacks: -16, .clarity: 10,
                                               .vibrance: 6, .sharpening: 45]),
        preset(13, "Golden Hour", .lifestyle, [.temperature: 20, .tint: 4, .highlights: -25, .shadows: 25, .vibrance: 18,
                                              .hsl(.orange, .saturation): 12, .hsl(.yellow, .saturation): 10]),
        preset(14, "Fresh Daylight", .lifestyle, [.exposure: 0.15, .contrast: 8, .shadows: 22, .vibrance: 20,
                                                 .hsl(.green, .saturation): -10, .hsl(.blue, .saturation): 8,
                                                 .clarity: 6]),
        preset(15, "Faded Film", .film, [.contrast: -6, .saturation: -12, .grain: 35, .hsl(.green, .hue): 18,
                                        .gradingHue(.shadows): 160, .gradingSaturation(.shadows): 12,
                                        .gradingHue(.highlights): 45, .gradingSaturation(.highlights): 14], curve: fade),
        preset(16, "Rich Chrome", .film, [.contrast: 20, .highlights: -18, .blacks: -10, .vibrance: 16, .grain: 20,
                                         .hsl(.blue, .hue): -12, .hsl(.red, .saturation): 10], curve: punch),
    ]
}
