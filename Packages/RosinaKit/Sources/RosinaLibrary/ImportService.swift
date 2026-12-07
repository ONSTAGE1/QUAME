import Foundation
import RosinaCatalogue
import RosinaExport

/// Metadata read from a photograph at import time.
public struct PhotoMetadata: Sendable, Equatable {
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
    public var latitude: Double?
    public var longitude: Double?

    public init(pixelWidth: Int? = nil, pixelHeight: Int? = nil, captureDate: Date? = nil,
                cameraMake: String? = nil, cameraModel: String? = nil, lensModel: String? = nil,
                iso: Int? = nil, aperture: Double? = nil, shutterSpeed: Double? = nil,
                focalLength: Double? = nil) {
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

/// Reads EXIF and dimensions from an image file without modifying it.
public protocol MetadataReading: Sendable {
    func readMetadata(at url: URL) -> PhotoMetadata?
}

public struct ImportProgress: Sendable {
    public var completed: Int
    public var total: Int
    public var currentFileName: String
}

public struct ImportSummary: Sendable {
    /// Photographs newly added to the catalogue.
    public var imported: [PhotoRecord] = []
    /// Files that were already in the catalogue and were left as they were.
    public var alreadyInCatalogue = 0
    /// Files that are not a recognised image format.
    public var unsupported = 0
    /// Files that could not be added, with the reason.
    public var failures: [(path: String, reason: String)] = []
    /// Files written by a copy-mode import.
    public var copiedPaths: [String] = []
    public var wasCancelled = false
}

/// Finds photographs in folders and adds references to them to the catalogue.
/// Originals are only ever opened for reading.
public final class ImportService: @unchecked Sendable {
    private let catalogue: Catalogue
    private let metadataReader: MetadataReading?

    public init(catalogue: Catalogue, metadataReader: MetadataReading?) {
        self.catalogue = catalogue
        self.metadataReader = metadataReader
    }

    /// Expands files and folders (recursively) into a flat, sorted list of
    /// regular, non-hidden files. Packages and hidden items are skipped.
    public static func collectFiles(from urls: [URL]) -> [URL] {
        let fileManager = FileManager.default
        var result: [URL] = []
        var seen = Set<String>()
        func appendFile(_ url: URL) {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted { result.append(URL(fileURLWithPath: path)) }
        }
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                guard let enumerator = fileManager.enumerator(
                    at: url, includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let fileURL as URL in enumerator {
                    let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
                    if values?.isRegularFile == true { appendFile(fileURL) }
                }
            } else {
                appendFile(url)
            }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Imports the given files and folders.
    /// - Parameters:
    ///   - options: add files where they are, or copy them into a destination first.
    ///   - progress: Called after each file is processed.
    ///   - isCancelled: Polled between files; return `true` to stop early.
    public func importItems(at urls: [URL], options: ImportOptions = ImportOptions(),
                            progress: (ImportProgress) -> Void = { _ in },
                            isCancelled: () -> Bool = { false }) -> ImportSummary {
        var summary = ImportSummary()
        var reserved = Set<String>()
        let files = Self.collectFiles(from: urls)
        for (index, file) in files.enumerated() {
            if isCancelled() {
                summary.wasCancelled = true
                break
            }
            importFile(file, sequence: index + 1, options: options, reserved: &reserved, into: &summary)
            progress(ImportProgress(completed: index + 1, total: files.count,
                                    currentFileName: file.lastPathComponent))
        }
        let keywords = Catalogue.cleanKeywords(options.keywords)
        if !keywords.isEmpty, !summary.imported.isEmpty {
            do {
                try catalogue.addKeywords(keywords, toPhotoIDs: summary.imported.map(\.id))
            } catch {
                summary.failures.append(("Keywords", String(describing: error)))
            }
        }
        return summary
    }

    private func importFile(_ source: URL, sequence: Int, options: ImportOptions, reserved: inout Set<String>,
                            into summary: inout ImportSummary) {
        guard let type = ImageFileType.detect(at: source) else {
            summary.unsupported += 1
            return
        }
        do {
            let sourceAttributes = try? FileManager.default.attributesOfItem(atPath: source.path)
            let sourceSize = (sourceAttributes?[.size] as? NSNumber)?.int64Value ?? 0
            if options.skipSuspectedDuplicates,
               try catalogue.hasPhoto(fileName: source.lastPathComponent, fileSize: sourceSize) {
                summary.alreadyInCatalogue += 1
                return
            }
            let metadata = metadataReader?.readMetadata(at: source)

            // In copy mode the catalogue references the copy; the source is only read.
            var file = source
            if let destination = options.copyDestination {
                let planned = ImportPlanner.destination(
                    for: source, destinationRoot: destination, organisation: options.organisation,
                    renameTemplate: options.renameTemplate, sequence: sequence, captureDate: metadata?.captureDate,
                    camera: metadata?.cameraModel, reserved: reserved,
                    exists: { FileManager.default.fileExists(atPath: $0) })
                reserved.insert(planned)
                let target = URL(fileURLWithPath: planned)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                // copyItem refuses to replace an existing file.
                try FileManager.default.copyItem(at: source, to: target)
                file = target
                summary.copiedPaths.append(planned)
            } else if try catalogue.contains(originalPath: file.path) {
                summary.alreadyInCatalogue += 1
                return
            }

            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            var photo = NewPhoto(
                originalPath: file.path,
                fileType: type.rawValue,
                isRaw: type.isRaw,
                fileSize: (attributes?[.size] as? NSNumber)?.int64Value ?? sourceSize,
                fileModifiedAt: attributes?[.modificationDate] as? Date,
                pixelWidth: metadata?.pixelWidth,
                pixelHeight: metadata?.pixelHeight,
                captureDate: metadata?.captureDate,
                cameraMake: metadata?.cameraMake,
                cameraModel: metadata?.cameraModel,
                lensModel: metadata?.lensModel,
                iso: metadata?.iso,
                aperture: metadata?.aperture,
                shutterSpeed: metadata?.shutterSpeed,
                focalLength: metadata?.focalLength)
            photo.importName = source.lastPathComponent
            photo.latitude = metadata?.latitude
            photo.longitude = metadata?.longitude
            if let record = try catalogue.add(photo) {
                summary.imported.append(record)
            } else {
                summary.alreadyInCatalogue += 1
            }
        } catch {
            summary.failures.append((source.path, String(describing: error)))
        }
    }
}

/// How photographs are brought into the catalogue.
public struct ImportOptions: Sendable {
    /// When set, files are copied here first and the copies are catalogued
    /// (for importing from a memory card). When `nil`, files are added where they are.
    public var copyDestination: URL?
    public var organisation: ImportOrganisation = .byDate
    /// A naming template for copies (tokens as in export: {name}, {seq}, {date}, {time}, {camera});
    /// `nil` keeps the original name.
    public var renameTemplate: String?
    /// Skip files whose name and size match a photograph already in the catalogue.
    public var skipSuspectedDuplicates = true
    /// Keywords given to every imported photograph.
    public var keywords: [String] = []

    public init(copyDestination: URL? = nil, organisation: ImportOrganisation = .byDate,
                renameTemplate: String? = nil, skipSuspectedDuplicates: Bool = true, keywords: [String] = []) {
        self.copyDestination = copyDestination
        self.organisation = organisation
        self.renameTemplate = renameTemplate
        self.skipSuspectedDuplicates = skipSuspectedDuplicates
        self.keywords = keywords
    }
}

public enum ImportOrganisation: String, CaseIterable, Codable, Sendable {
    /// Everything in the destination folder.
    case intoOneFolder
    /// Year / year-month-day folders from the capture date.
    case byDate

    public var displayName: String {
        switch self {
        case .intoOneFolder: return "Into One Folder"
        case .byDate: return "By Date (2026/2026-12-07)"
        }
    }
}

/// Where a copied file goes. Never returns a path that exists or was already
/// chosen in the same import.
public enum ImportPlanner {
    public static func destination(for source: URL, destinationRoot: URL, organisation: ImportOrganisation,
                                   renameTemplate: String?, sequence: Int, captureDate: Date?, camera: String?,
                                   reserved: Set<String>, timeZone: TimeZone = .current,
                                   exists: (String) -> Bool) -> String {
        var folder = destinationRoot
        if organisation == .byDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            if let date = captureDate {
                formatter.dateFormat = "yyyy"
                folder.appendPathComponent(formatter.string(from: date), isDirectory: true)
                formatter.dateFormat = "yyyy-MM-dd"
                folder.appendPathComponent(formatter.string(from: date), isDirectory: true)
            } else {
                folder.appendPathComponent("Undated", isDirectory: true)
            }
        }
        let originalName = source.deletingPathExtension().lastPathComponent
        var baseName = originalName
        if let template = renameTemplate?.trimmingCharacters(in: .whitespaces), !template.isEmpty {
            baseName = NamingTemplate.render(template, context: NamingContext(
                originalName: originalName, sequence: sequence, captureDate: captureDate, camera: camera))
        }
        return ExportPlanner.destination(folder: folder.path, baseName: baseName,
                                         fileExtension: source.pathExtension, reserved: reserved,
                                         protectedPaths: [source.path], exists: exists)
    }
}
