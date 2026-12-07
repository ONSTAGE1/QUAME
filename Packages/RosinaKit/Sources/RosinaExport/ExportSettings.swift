import Foundation

public enum ExportFormat: String, CaseIterable, Codable, Sendable {
    case jpeg, tiff, png

    public var displayName: String { rawValue.uppercased() }
    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .tiff: return "tif"
        case .png: return "png"
        }
    }
}

public enum ExportColorSpace: String, CaseIterable, Codable, Sendable {
    case sRGB, adobeRGB, proPhotoRGB

    public var displayName: String {
        switch self {
        case .sRGB: return "sRGB"
        case .adobeRGB: return "Adobe RGB (1998)"
        case .proPhotoRGB: return "ProPhoto RGB"
        }
    }
}

/// Everything that defines one export. Also the content of an export preset.
public struct ExportSettings: Codable, Equatable, Sendable {
    public var format = ExportFormat.jpeg
    /// JPEG quality, 0...1.
    public var quality = 0.9
    /// Longest edge in pixels, or `nil` to export at full resolution.
    public var longEdge: Int?
    /// Enlargement factor (1 or 2), used when `longEdge` is not set. This is
    /// conventional Lanczos resampling with light sharpening, not AI upscaling.
    public var upscaleFactor = 1
    public var dpi = 300
    public var colorSpace = ExportColorSpace.sRGB
    /// 16 bits per channel for TIFF and PNG.
    public var sixteenBit = false
    public var namingTemplate = "{name}"
    public var outputFolder = ""
    public var watermarkText = ""
    /// Watermark opacity, 0...1.
    public var watermarkOpacity = 0.5

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(ExportFormat.self, forKey: .format) ?? .jpeg
        quality = try c.decodeIfPresent(Double.self, forKey: .quality) ?? 0.9
        longEdge = try c.decodeIfPresent(Int.self, forKey: .longEdge)
        upscaleFactor = try c.decodeIfPresent(Int.self, forKey: .upscaleFactor) ?? 1
        dpi = try c.decodeIfPresent(Int.self, forKey: .dpi) ?? 300
        colorSpace = try c.decodeIfPresent(ExportColorSpace.self, forKey: .colorSpace) ?? .sRGB
        sixteenBit = try c.decodeIfPresent(Bool.self, forKey: .sixteenBit) ?? false
        namingTemplate = try c.decodeIfPresent(String.self, forKey: .namingTemplate) ?? "{name}"
        outputFolder = try c.decodeIfPresent(String.self, forKey: .outputFolder) ?? ""
        watermarkText = try c.decodeIfPresent(String.self, forKey: .watermarkText) ?? ""
        watermarkOpacity = try c.decodeIfPresent(Double.self, forKey: .watermarkOpacity) ?? 0.5
    }
}

public struct ExportPreset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var settings: ExportSettings
    public var isBuiltIn: Bool

    public init(name: String, settings: ExportSettings, isBuiltIn: Bool = false) {
        self.id = UUID()
        self.name = name
        self.settings = settings
        self.isBuiltIn = isBuiltIn
    }

    public static let builtIn: [ExportPreset] = {
        var full = ExportSettings()
        full.quality = 0.95
        var web = ExportSettings()
        web.longEdge = 2048
        web.quality = 0.85
        web.dpi = 72
        var print = ExportSettings()
        print.format = .tiff
        print.sixteenBit = true
        print.colorSpace = .adobeRGB
        return [ExportPreset(name: "Full-Size JPEG", settings: full, isBuiltIn: true),
                ExportPreset(name: "Web · 2048 px JPEG", settings: web, isBuiltIn: true),
                ExportPreset(name: "Print · 16-bit TIFF, Adobe RGB", settings: print, isBuiltIn: true)]
    }()
}

/// Values available to a file-naming template.
public struct NamingContext: Sendable {
    public var originalName: String
    public var sequence: Int
    public var captureDate: Date?
    public var rating: Int
    public var camera: String?

    public init(originalName: String, sequence: Int, captureDate: Date? = nil, rating: Int = 0, camera: String? = nil) {
        self.originalName = originalName
        self.sequence = sequence
        self.captureDate = captureDate
        self.rating = rating
        self.camera = camera
    }
}

/// File-naming templates. Tokens: `{name}` original name without extension,
/// `{seq}` four-digit sequence number, `{date}` capture date as yyyyMMdd,
/// `{time}` capture time as HHmmss, `{rating}`, `{camera}`.
public enum NamingTemplate {
    public static let tokens = ["{name}", "{seq}", "{date}", "{time}", "{rating}", "{camera}"]

    public static func render(_ template: String, context: NamingContext) -> String {
        func formatted(_ format: String) -> String {
            guard let date = context.captureDate else { return "" }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone.current
            formatter.dateFormat = format
            return formatter.string(from: date)
        }
        var name = template.isEmpty ? "{name}" : template
        name = name.replacingOccurrences(of: "{name}", with: context.originalName)
        name = name.replacingOccurrences(of: "{seq}", with: String(format: "%04d", context.sequence))
        name = name.replacingOccurrences(of: "{date}", with: formatted("yyyyMMdd"))
        name = name.replacingOccurrences(of: "{time}", with: formatted("HHmmss"))
        name = name.replacingOccurrences(of: "{rating}", with: String(context.rating))
        name = name.replacingOccurrences(of: "{camera}", with: context.camera ?? "")
        return sanitise(name, fallback: context.originalName)
    }

    /// Removes characters that are unsafe in file names.
    static func sanitise(_ name: String, fallback: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)
        var cleaned = name.components(separatedBy: illegal).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        if cleaned.isEmpty { cleaned = fallback.isEmpty ? "Untitled" : fallback }
        return cleaned
    }
}

/// Chooses destination paths so that an export can never overwrite an
/// original photograph or any existing file.
public enum ExportPlanner {
    /// - Parameters:
    ///   - exists: whether a file already exists at a path.
    ///   - reserved: paths already assigned earlier in the same batch.
    ///   - protectedPaths: paths of original photographs; never returned.
    public static func destination(folder: String, baseName: String, fileExtension: String,
                                   reserved: Set<String>, protectedPaths: Set<String>,
                                   exists: (String) -> Bool) -> String {
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        var attempt = 0
        while true {
            let name = attempt == 0 ? baseName : "\(baseName)-\(attempt)"
            let path = directory.appendingPathComponent(name).appendingPathExtension(fileExtension).path
            let key = path.lowercased()   // macOS volumes are usually case-insensitive
            let isTaken = reserved.contains { $0.lowercased() == key }
                || protectedPaths.contains { $0.lowercased() == key }
                || exists(path)
            if !isTaken { return path }
            attempt += 1
        }
    }
}
