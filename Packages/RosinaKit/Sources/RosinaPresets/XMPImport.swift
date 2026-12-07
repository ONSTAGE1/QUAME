import Foundation
import RosinaDevelop

/// Imports Lightroom / Camera Raw XMP presets where possible.
///
/// Adobe's and Rosina's rendering engines are different, so an imported preset
/// is a translation of the slider values, not a pixel-identical look. Settings
/// with no Rosina equivalent are reported, not silently dropped.
public enum XMPImport {
    public struct Result: Sendable {
        public var preset: Preset
        /// Camera Raw settings found in the file that Rosina could not translate.
        public var unsupported: [String]
    }

    public enum ImportError: Error, CustomStringConvertible {
        case notAPreset
        public var description: String { "This file contains no Camera Raw settings Rosina can read." }
    }

    private static let direct: [String: AdjustmentID] = {
        var map: [String: AdjustmentID] = [
            "Exposure2012": .exposure, "Contrast2012": .contrast, "Highlights2012": .highlights,
            "Shadows2012": .shadows, "Whites2012": .whites, "Blacks2012": .blacks,
            "Vibrance": .vibrance, "Saturation": .saturation, "Texture": .texture, "Clarity2012": .clarity,
            "Dehaze": .dehaze, "Sharpness": .sharpening, "SharpenRadius": .sharpenRadius,
            "LuminanceSmoothing": .noiseReduction, "GrainAmount": .grain, "PostCropVignetteAmount": .vignette,
            "IncrementalTemperature": .temperature, "IncrementalTint": .tint,
            "SplitToningShadowHue": .gradingHue(.shadows), "SplitToningShadowSaturation": .gradingSaturation(.shadows),
            "SplitToningHighlightHue": .gradingHue(.highlights),
            "SplitToningHighlightSaturation": .gradingSaturation(.highlights),
            "SplitToningBalance": .gradingBalance,
            "ColorGradeMidtoneHue": .gradingHue(.midtones), "ColorGradeMidtoneSat": .gradingSaturation(.midtones),
            "ColorGradeShadowLum": .gradingLuminance(.shadows), "ColorGradeMidtoneLum": .gradingLuminance(.midtones),
            "ColorGradeHighlightLum": .gradingLuminance(.highlights),
            "RedHue": .calibrationHue(.red), "RedSaturation": .calibrationSaturation(.red),
            "GreenHue": .calibrationHue(.green), "GreenSaturation": .calibrationSaturation(.green),
            "BlueHue": .calibrationHue(.blue), "BlueSaturation": .calibrationSaturation(.blue),
        ]
        for band in HSLBand.allCases {
            let name = band.rawValue.capitalized
            map["HueAdjustment\(name)"] = .hsl(band, .hue)
            map["SaturationAdjustment\(name)"] = .hsl(band, .saturation)
            map["LuminanceAdjustment\(name)"] = .hsl(band, .luminance)
        }
        return map
    }()

    /// Settings that describe the file or the tool rather than a look.
    private static let ignored: Set<String> = [
        "Version", "ProcessVersion", "PresetType", "Cluster", "UUID", "SupportsAmount", "SupportsAmount2",
        "SupportsColor", "SupportsMonochrome", "SupportsHighDynamicRange", "SupportsNormalDynamicRange",
        "SupportsSceneReferred", "SupportsOutputReferred", "CameraModelRestriction", "Copyright", "ContactInfo",
        "HasSettings", "Name", "ShortName", "SortName", "Group", "Description", "WhiteBalance", "ToneCurveName2012",
        "CameraProfile", "RequiresRGBTables", "ConvertToGrayscale", "AlreadyApplied", "HasCrop",
    ]

    public static func importPreset(from data: Data, fallbackName: String,
                                    category: PresetCategory = .film) throws -> Result {
        let text = String(decoding: data, as: UTF8.self)
        var settings: [String: String] = [:]
        // Camera Raw settings appear as attributes: crs:Contrast2012="+25"
        scan(text, pattern: #"crs:([A-Za-z0-9]+)\s*=\s*"([^"]*)""#) { settings[$0] = $1 }
        // ...or, in some files, as elements: <crs:Contrast2012>+25</crs:Contrast2012>
        scan(text, pattern: #"<crs:([A-Za-z0-9]+)>([^<]+)</crs:[A-Za-z0-9]+>"#) { settings[$0] = settings[$0] ?? $1 }
        guard !settings.isEmpty else { throw ImportError.notAPreset }

        var values: [String: Double] = [:]
        var unsupported: [String] = []
        for (key, raw) in settings {
            if let id = direct[key] {
                guard let number = Double(raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "+", with: "")),
                      let descriptor = Adjustments.descriptor(id) else { continue }
                let clamped = min(max(number, descriptor.range.lowerBound), descriptor.range.upperBound)
                if clamped != descriptor.defaultValue { values[id.rawValue] = clamped }
            } else if !ignored.contains(key), !key.hasPrefix("ToneCurve"), raw != "0", raw != "+0", raw != "False",
                      !raw.isEmpty {
                unsupported.append(key)
            }
        }

        var curves = ToneCurves()
        for (element, channel) in [("ToneCurvePV2012", CurveChannel.master), ("ToneCurvePV2012Red", .red),
                                   ("ToneCurvePV2012Green", .green), ("ToneCurvePV2012Blue", .blue)] {
            guard let block = firstMatch(text, pattern: "<crs:\(element)>(.*?)</crs:\(element)>") else { continue }
            var points: [CurvePoint] = []
            scan(block, pattern: #"<rdf:li>\s*([0-9.]+)\s*,\s*([0-9.]+)\s*</rdf:li>"#) { x, y in
                if let px = Double(x), let py = Double(y) { points.append(CurvePoint(x: px / 255, y: py / 255)) }
            }
            // A straight line from corner to corner is no curve at all.
            if points.contains(where: { abs($0.x - $0.y) > 0.002 }) { curves[channel] = points }
        }

        let name = firstMatch(text, pattern: #"<crs:Name>.*?<rdf:li[^>]*>([^<]+)</rdf:li>"#)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isMonochrome = settings["ConvertToGrayscale"] == "True"
        let content = PresetContent(values: values, curves: curves.isIdentity ? nil : curves,
                                    profile: isMonochrome ? .monochrome : nil)
        guard !values.isEmpty || content.curves != nil || content.profile != nil else { throw ImportError.notAPreset }
        return Result(preset: Preset(name: (name?.isEmpty == false ? name : nil) ?? fallbackName,
                                     category: category, content: content),
                      unsupported: unsupported.sorted())
    }

    private static func scan(_ text: String, pattern: String, _ body: (String, String) -> Void) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) where match.numberOfRanges >= 3 {
            if let a = Range(match.range(at: 1), in: text), let b = Range(match.range(at: 2), in: text) {
                body(String(text[a]), String(text[b]))
            }
        }
    }

    private static func firstMatch(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
