import Foundation

/// One tile of a large image, for processing it piece by piece.
public struct Tile: Equatable, Sendable {
    /// The region to process, including overlap with its neighbours.
    public var x: Int, y: Int, width: Int, height: Int
    /// The part of the region to keep (overlap removed). Kept regions cover
    /// the image exactly once.
    public var keepX: Int, keepY: Int, keepWidth: Int, keepHeight: Int
}

public enum TilePlanner {
    /// Divides an image into tiles no larger than `tileSize`, overlapping by
    /// `overlap` pixels so a model sees context across tile borders.
    public static func tiles(width: Int, height: Int, tileSize: Int, overlap: Int) -> [Tile] {
        guard width > 0, height > 0, tileSize > 0 else { return [] }
        let margin = min(max(overlap, 0), (tileSize - 1) / 2)
        let step = tileSize - 2 * margin
        func spans(_ length: Int) -> [(start: Int, size: Int, keepStart: Int, keepSize: Int)] {
            if length <= tileSize { return [(0, length, 0, length)] }
            var result: [(Int, Int, Int, Int)] = []
            var keepStart = 0
            while keepStart < length {
                let keepSize = min(step, length - keepStart)
                var start = max(keepStart - margin, 0)
                let end = min(keepStart + keepSize + margin, length)
                // Keep tiles full-sized at the far edge where possible.
                if end - start < tileSize { start = max(end - tileSize, 0) }
                result.append((start, min(tileSize, length - start), keepStart, keepSize))
                keepStart += keepSize
            }
            return result
        }
        var tiles: [Tile] = []
        for row in spans(height) {
            for column in spans(width) {
                tiles.append(Tile(x: column.start, y: row.start, width: column.size, height: row.size,
                                  keepX: column.keepStart, keepY: row.keepStart,
                                  keepWidth: column.keepSize, keepHeight: row.keepSize))
            }
        }
        return tiles
    }
}

public enum TiledProcessingError: Error, Equatable {
    case cancelled
    case tileFailed(index: Int, reason: String)
}

/// Runs work tile by tile with progress reporting, cancellation and failure handling.
public enum TiledProcessor {
    /// - Parameters:
    ///   - progress: called with a fraction 0...1 after each tile.
    ///   - isCancelled: polled before each tile.
    /// - Returns: one result per tile, in order.
    public static func run<T>(_ tiles: [Tile], progress: (Double) -> Void = { _ in },
                              isCancelled: () -> Bool = { false },
                              process: (Tile) throws -> T) throws -> [T] {
        var results: [T] = []
        results.reserveCapacity(tiles.count)
        for (index, tile) in tiles.enumerated() {
            if isCancelled() { throw TiledProcessingError.cancelled }
            do {
                results.append(try process(tile))
            } catch {
                throw TiledProcessingError.tileFailed(index: index, reason: String(describing: error))
            }
            progress(Double(index + 1) / Double(tiles.count))
        }
        return results
    }
}

/// A model file found in Rosina's Models folder.
public struct ModelRecord: Equatable, Identifiable, Sendable {
    public var name: String
    public var version: String
    public var url: URL
    public var id: String { url.path }

    /// Reads the name and version from a file name such as
    /// `SkinSegmentation-v1.2.mlmodelc`. Without a `-v` suffix the version is "1".
    public static func parse(_ url: URL) -> ModelRecord? {
        guard ["mlmodelc", "mlpackage", "mlmodel"].contains(url.pathExtension.lowercased()) else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent
        if let range = stem.range(of: "-v", options: .backwards) {
            let version = String(stem[range.upperBound...])
            let name = String(stem[..<range.lowerBound])
            if !name.isEmpty, !version.isEmpty, version.allSatisfy({ $0.isNumber || $0 == "." }) {
                return ModelRecord(name: name, version: version, url: url)
            }
        }
        return ModelRecord(name: stem, version: "1", url: url)
    }

    /// Compares dotted versions numerically ("1.10" is newer than "1.9").
    public static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(x.count, y.count) {
            let l = index < x.count ? x[index] : 0, r = index < y.count ? y[index] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// The models in a folder, keeping only the newest version of each name.
    public static func scan(_ directory: URL) -> [ModelRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var newest: [String: ModelRecord] = [:]
        for record in files.compactMap(parse) {
            if let existing = newest[record.name], !isVersion(record.version, newerThan: existing.version) { continue }
            newest[record.name] = record
        }
        return newest.values.sorted { $0.name < $1.name }
    }
}
