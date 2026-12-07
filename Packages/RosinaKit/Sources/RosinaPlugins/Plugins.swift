import Foundation
import RosinaCatalogue
import RosinaExport

/// What a plugin adds to Rosina.
public enum PluginKind: String, Codable, Sendable {
    /// A conversational assistant (Claude).
    case assistant
    /// Sends a rendered copy of a photograph to another Mac app and brings
    /// the result back into the catalogue ("Edit In").
    case externalEditor
    /// Prepares finished photographs for a client-delivery service.
    case delivery
}

/// One plugin, as listed in Settings, where it can be switched on or off.
public struct PluginDescriptor: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let kind: PluginKind
    public let summary: String
    /// Whether it sends anything over the internet.
    public let usesNetwork: Bool
}

public enum PluginRegistry {
    public static let builtIn: [PluginDescriptor] = [
        PluginDescriptor(id: "claude", name: "Claude", kind: .assistant,
                         summary: "Optional assistant that can find, rate and edit photographs with your approval. Needs an Anthropic API key.",
                         usesNetwork: true),
        PluginDescriptor(id: "edit-in", name: "Edit In", kind: .externalEditor,
                         summary: "Open a rendered copy of a photograph in another Mac app (for example a retouching app) and bring the result back into the catalogue.",
                         usesNetwork: false),
        PluginDescriptor(id: "pixieset", name: "Pixieset", kind: .delivery,
                         summary: "Collect finished photographs per client collection, export new and changed ones ready for upload, and open the collection in Pixieset.",
                         usesNetwork: false),
    ]

    public static func descriptor(_ id: String) -> PluginDescriptor? { builtIn.first { $0.id == id } }
}

// MARK: - Edit In

/// Another Mac app that photographs can be sent to.
public struct ExternalEditor: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Shown in menus, e.g. "Reblum".
    public var name: String
    /// Path to the application bundle, e.g. /Applications/Reblum.app.
    public var appPath: String
    public var format: ExportFormat
    public var sixteenBit: Bool
    public var colorSpace: ExportColorSpace

    public init(name: String, appPath: String, format: ExportFormat = .tiff, sixteenBit: Bool = true,
                colorSpace: ExportColorSpace = .adobeRGB, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.format = format
        self.sixteenBit = sixteenBit
        self.colorSpace = colorSpace
    }

    /// The name of an application bundle without ".app".
    public static func displayName(forAppAt path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "External Editor" }
        let name = URL(fileURLWithPath: trimmed).deletingPathExtension().lastPathComponent
        return name.isEmpty ? "External Editor" : name
    }

    /// Export settings for the copy handed to the app: full resolution, no
    /// watermark, named "<original>-Edit".
    public func exportSettings(outputFolder: String) -> ExportSettings {
        var settings = ExportSettings()
        settings.format = format
        settings.sixteenBit = sixteenBit && format != .jpeg
        settings.quality = 0.95
        settings.colorSpace = colorSpace
        settings.longEdge = nil
        settings.namingTemplate = "{name}-Edit"
        settings.outputFolder = outputFolder
        settings.watermarkText = ""
        return settings
    }
}

// MARK: - Pixieset

/// A Pixieset client collection that photographs are delivered to.
///
/// Rosina does not talk to Pixieset's servers: it exports the photographs
/// that are new or changed since the last delivery into an upload folder and
/// opens the collection's page, where they are uploaded.
public struct DeliveryCollection: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// The collection's address in Pixieset, e.g. https://galleries.pixieset.com/collections/… (optional).
    public var url: String
    /// The set within the collection, e.g. "Ceremony" (optional).
    public var setName: String
    public var quality: Double
    /// Longest edge in pixels; `nil` for full resolution.
    public var longEdge: Int?
    public var watermarkText: String

    public init(name: String, url: String = "", setName: String = "", quality: Double = 0.92,
                longEdge: Int? = nil, watermarkText: String = "", id: String = UUID().uuidString) {
        self.id = id
        self.name = name
        self.url = url
        self.setName = setName
        self.quality = quality
        self.longEdge = longEdge
        self.watermarkText = watermarkText
    }

    /// Only https addresses on pixieset.com (or its subdomains) are opened.
    public static func isValidPixiesetURL(_ text: String) -> Bool {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)),
              url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "pixieset.com" || host.hasSuffix(".pixieset.com")
    }

    /// The upload folder for one delivery: "<root>/<collection>/<set>/Upload <date time>".
    public func batchFolder(root: String, date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        var url = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent(Self.folderName(name, fallback: "Collection"), isDirectory: true)
        if !setName.trimmingCharacters(in: .whitespaces).isEmpty {
            url.appendPathComponent(Self.folderName(setName, fallback: "Set"), isDirectory: true)
        }
        return url.appendingPathComponent("Upload \(formatter.string(from: date))", isDirectory: true).path
    }

    /// A safe single folder name: no path separators, no leading dots.
    static func folderName(_ text: String, fallback: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)
        var cleaned = text.components(separatedBy: illegal).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        return cleaned.isEmpty ? fallback : cleaned
    }

    /// Settings for the delivered files: sRGB JPEG, as client galleries display.
    public func exportSettings(outputFolder: String) -> ExportSettings {
        var settings = ExportSettings()
        settings.format = .jpeg
        settings.quality = min(max(quality, 0.5), 1)
        settings.colorSpace = .sRGB
        settings.longEdge = longEdge
        settings.namingTemplate = "{name}"
        settings.outputFolder = outputFolder
        settings.watermarkText = watermarkText
        return settings
    }
}

/// Which photographs of a collection still need delivering.
public struct DeliveryStatus: Equatable, Sendable {
    /// Never delivered.
    public var new: [Int64] = []
    /// Delivered, but edited since.
    public var modified: [Int64] = []
    /// Delivered and unchanged.
    public var delivered: [Int64] = []

    public var pending: [Int64] { new + modified }

    public init(new: [Int64] = [], modified: [Int64] = [], delivered: [Int64] = []) {
        self.new = new
        self.modified = modified
        self.delivered = delivered
    }

    /// - Parameter editedAt: when each photograph's edit last changed.
    public static func classify(_ members: [Catalogue.DeliveryMember], editedAt: [Int64: Date]) -> DeliveryStatus {
        var status = DeliveryStatus()
        for member in members {
            guard let deliveredAt = member.deliveredAt else {
                status.new.append(member.photoID)
                continue
            }
            if let edited = editedAt[member.photoID], edited > deliveredAt {
                status.modified.append(member.photoID)
            } else {
                status.delivered.append(member.photoID)
            }
        }
        return status
    }
}
