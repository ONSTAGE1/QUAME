import Foundation
import RosinaCatalogue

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
    ///   - progress: Called after each file is processed.
    ///   - isCancelled: Polled between files; return `true` to stop early.
    public func importItems(at urls: [URL],
                            progress: (ImportProgress) -> Void = { _ in },
                            isCancelled: () -> Bool = { false }) -> ImportSummary {
        var summary = ImportSummary()
        let files = Self.collectFiles(from: urls)
        for (index, file) in files.enumerated() {
            if isCancelled() {
                summary.wasCancelled = true
                break
            }
            importFile(file, into: &summary)
            progress(ImportProgress(completed: index + 1, total: files.count,
                                    currentFileName: file.lastPathComponent))
        }
        return summary
    }

    private func importFile(_ file: URL, into summary: inout ImportSummary) {
        guard let type = ImageFileType.detect(at: file) else {
            summary.unsupported += 1
            return
        }
        do {
            if try catalogue.contains(originalPath: file.path) {
                summary.alreadyInCatalogue += 1
                return
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            let metadata = metadataReader?.readMetadata(at: file)
            let photo = NewPhoto(
                originalPath: file.path,
                fileType: type.rawValue,
                isRaw: type.isRaw,
                fileSize: (attributes?[.size] as? NSNumber)?.int64Value ?? 0,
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
            if let record = try catalogue.add(photo) {
                summary.imported.append(record)
            } else {
                summary.alreadyInCatalogue += 1
            }
        } catch {
            summary.failures.append((file.path, String(describing: error)))
        }
    }
}
