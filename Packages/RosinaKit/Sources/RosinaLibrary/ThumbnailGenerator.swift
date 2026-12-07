#if canImport(ImageIO)
import Foundation
import ImageIO
import CoreGraphics

/// Decodes photographs (RAW included) and maintains the on-disk thumbnail cache.
/// The cache lives in Rosina's own Application Support folder; nothing is ever
/// written next to, or into, an original photograph.
public struct ThumbnailGenerator: Sendable {
    public let cacheDirectory: URL
    public let maxPixelSize: Int

    public init(cacheDirectory: URL, maxPixelSize: Int = 640) {
        self.cacheDirectory = cacheDirectory
        self.maxPixelSize = maxPixelSize
    }

    public func cacheURL(forPhotoID id: Int64) -> URL {
        cacheDirectory.appendingPathComponent("\(id).jpg")
    }

    /// Decodes an orientation-corrected image no larger than `maxPixelSize` on
    /// its longest side. Pass `nil` to decode at the photograph's full resolution.
    public static func decodeImage(at url: URL, maxPixelSize: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var limit = maxPixelSize
        if limit == nil,
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            if max(width, height) > 0 { limit = max(width, height) }
        }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let limit { options[kCGImageSourceThumbnailMaxPixelSize] = limit }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Fast path for grid thumbnails: uses the preview embedded in the file
    /// when it is large enough, otherwise decodes the image itself.
    public static func decodeThumbnail(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let embeddedOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, embeddedOptions as CFDictionary),
           max(image.width, image.height) >= min(maxPixelSize, 320) {
            return image
        }
        return decodeImage(at: url, maxPixelSize: maxPixelSize)
    }

    /// Returns the cached thumbnail file for a photograph, creating it if needed.
    public func ensureThumbnail(forPhotoID id: Int64, original: URL) -> URL? {
        let destinationURL = cacheURL(forPhotoID: id)
        if FileManager.default.fileExists(atPath: destinationURL.path) { return destinationURL }
        guard let image = Self.decodeThumbnail(at: original, maxPixelSize: maxPixelSize) else { return nil }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL, "public.jpeg" as CFString, 1, nil) else { return nil }
        let properties = [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        return CGImageDestinationFinalize(destination) ? destinationURL : nil
    }

    public func removeThumbnail(forPhotoID id: Int64) {
        try? FileManager.default.removeItem(at: cacheURL(forPhotoID: id))
    }

    /// Total size of the thumbnail cache in bytes.
    public func cacheSize() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { total, file in
            total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    public func clearCache() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "jpg" {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
#endif
