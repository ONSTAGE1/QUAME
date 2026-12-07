import Foundation

/// Colour labels a photographer can assign to a photograph.
public enum ColorLabel: Int, CaseIterable, Sendable, Codable {
    case none = 0, red, yellow, green, blue, purple

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .red: return "Red"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .purple: return "Purple"
        }
    }
}

/// Pick and reject flags. Rejecting only marks a photograph; nothing is deleted.
public enum PhotoFlag: Int, CaseIterable, Codable, Sendable {
    case rejected = -1, none = 0, picked = 1

    public var displayName: String {
        switch self {
        case .rejected: return "Rejected"
        case .none: return "Unflagged"
        case .picked: return "Picked"
        }
    }
}

/// Which flags a query should return.
public enum FlagFilter: String, CaseIterable, Codable, Sendable {
    case any, picked, unflagged, rejected, notRejected

    public var displayName: String {
        switch self {
        case .any: return "Any Flag"
        case .picked: return "Picked"
        case .unflagged: return "Unflagged"
        case .rejected: return "Rejected"
        case .notRejected: return "Not Rejected"
        }
    }
}

/// One photograph in the catalogue. The catalogue only ever stores a
/// *reference* to the original file; the original is never modified.
public struct PhotoRecord: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var originalPath: String
    public var fileName: String
    public var folderPath: String
    /// Lower-case format identifier, e.g. "cr3", "jpeg".
    public var fileType: String
    public var isRaw: Bool
    public var fileSize: Int64
    public var fileModifiedAt: Date?
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var captureDate: Date?
    public var cameraMake: String?
    public var cameraModel: String?
    public var lensModel: String?
    public var iso: Int?
    public var aperture: Double?
    public var shutterSpeed: Double?
    public var focalLength: Double?
    public var rating: Int
    public var colorLabel: ColorLabel
    public var importedAt: Date
    public var flag: PhotoFlag = .none
    public var title: String?
    public var caption: String?
    /// For a virtual copy: the catalogue entry it was copied from.
    public var masterID: Int64?
    /// For a virtual copy: its name, e.g. "Copy 1".
    public var copyName: String?

    public var originalURL: URL { URL(fileURLWithPath: originalPath) }
    public var isVirtualCopy: Bool { masterID != nil }
    public var latitude: Double?
    public var longitude: Double?
    public var hasLocation: Bool { latitude != nil && longitude != nil }

    /// The file name, with the copy's name for a virtual copy.
    public var displayName: String { copyName.map { "\(fileName) (\($0))" } ?? fileName }
}

/// The values needed to add a photograph to the catalogue.
public struct NewPhoto: Sendable {
    public var originalPath: String
    public var fileType: String
    public var isRaw: Bool
    public var fileSize: Int64
    public var fileModifiedAt: Date?
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var captureDate: Date?
    public var cameraMake: String?
    public var cameraModel: String?
    public var lensModel: String?
    public var iso: Int?
    public var aperture: Double?
    public var shutterSpeed: Double?
    public var focalLength: Double?
    /// The file's name when it was imported, if it was renamed while copying.
    public var importName: String?
    public var latitude: Double?
    public var longitude: Double?

    public init(originalPath: String, fileType: String, isRaw: Bool, fileSize: Int64 = 0,
                fileModifiedAt: Date? = nil, pixelWidth: Int? = nil, pixelHeight: Int? = nil,
                captureDate: Date? = nil, cameraMake: String? = nil, cameraModel: String? = nil,
                lensModel: String? = nil, iso: Int? = nil, aperture: Double? = nil,
                shutterSpeed: Double? = nil, focalLength: Double? = nil) {
        self.originalPath = originalPath
        self.fileType = fileType
        self.isRaw = isRaw
        self.fileSize = fileSize
        self.fileModifiedAt = fileModifiedAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.captureDate = captureDate
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.iso = iso
        self.aperture = aperture
        self.shutterSpeed = shutterSpeed
        self.focalLength = focalLength
    }
}

/// Which file kinds a query should return.
public enum FileKindFilter: String, CaseIterable, Sendable {
    case all, raw, nonRaw
}

public enum PhotoSortOrder: String, CaseIterable, Sendable {
    case captureDateNewest, captureDateOldest, fileName, ratingHighest, importedNewest

    public var displayName: String {
        switch self {
        case .captureDateNewest: return "Capture Date (Newest)"
        case .captureDateOldest: return "Capture Date (Oldest)"
        case .fileName: return "File Name"
        case .ratingHighest: return "Rating"
        case .importedNewest: return "Import Date"
        }
    }
}

/// Search and filter criteria. Every criterion is optional; they combine with AND.
public struct PhotoFilter: Equatable, Sendable {
    /// Matches file name, folder, camera or lens (case-insensitive substring).
    public var searchText: String = ""
    public var minimumRating: Int = 0
    public var colorLabel: ColorLabel?
    public var fileKind: FileKindFilter = .all
    public var cameraModel: String?
    /// Restricts results to photographs directly inside this folder.
    public var folderPath: String?
    public var flag: FlagFilter = .any
    /// Only photographs with this keyword.
    public var keyword: String?
    /// Only photographs in this (non-smart) collection.
    public var collectionID: Int64?
    /// Only these photographs (used for smart collections).
    public var photoIDs: Set<Int64>?

    public init() {}

    public var isActive: Bool { self != PhotoFilter() }
}

public struct FolderSummary: Identifiable, Equatable, Sendable {
    public var path: String
    public var photoCount: Int
    public var id: String { path }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}
