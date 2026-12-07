import AppKit
import RosinaCatalogue
import RosinaLibrary

/// Loads thumbnails off the main thread, backed by an in-memory cache and the
/// on-disk thumbnail cache maintained by `ThumbnailGenerator`.
final class ThumbnailStore: @unchecked Sendable {
    let generator: ThumbnailGenerator
    private let memoryCache = NSCache<NSNumber, NSImage>()
    private let queue = OperationQueue()

    init(generator: ThumbnailGenerator) {
        self.generator = generator
        memoryCache.countLimit = 3000
        queue.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
        queue.qualityOfService = .userInitiated
    }

    func cachedThumbnail(forPhotoID id: Int64) -> NSImage? {
        memoryCache.object(forKey: NSNumber(value: id))
    }

    /// Returns the thumbnail for a photograph, generating and caching it if needed.
    func thumbnail(for photo: PhotoRecord) async -> NSImage? {
        if let cached = cachedThumbnail(forPhotoID: photo.id) { return cached }
        let generator = self.generator
        let memoryCache = self.memoryCache
        return await withCheckedContinuation { (continuation: CheckedContinuation<NSImage?, Never>) in
            queue.addOperation {
                var image: NSImage?
                if let url = generator.ensureThumbnail(forPhotoID: photo.id, original: photo.originalURL),
                   let data = try? Data(contentsOf: url) {
                    image = NSImage(data: data)
                }
                if let image {
                    memoryCache.setObject(image, forKey: NSNumber(value: photo.id))
                }
                continuation.resume(returning: image)
            }
        }
    }

    /// Generates on-disk thumbnails in the background for newly imported photographs.
    func prepareThumbnails(for photos: [PhotoRecord]) {
        let generator = self.generator
        for photo in photos {
            let operation = BlockOperation {
                _ = generator.ensureThumbnail(forPhotoID: photo.id, original: photo.originalURL)
            }
            operation.queuePriority = .low
            operation.qualityOfService = .utility
            queue.addOperation(operation)
        }
    }

    func forget(photoIDs: [Int64]) {
        for id in photoIDs {
            memoryCache.removeObject(forKey: NSNumber(value: id))
            generator.removeThumbnail(forPhotoID: id)
        }
    }

    func clearAll() {
        memoryCache.removeAllObjects()
        generator.clearCache()
    }

    /// Decodes the photograph at full resolution, orientation corrected.
    func fullResolutionImage(for photo: PhotoRecord) async -> NSImage? {
        let url = photo.originalURL
        return await withCheckedContinuation { (continuation: CheckedContinuation<NSImage?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let cgImage = ThumbnailGenerator.decodeImage(at: url, maxPixelSize: nil) else {
                    continuation.resume(returning: nil)
                    return
                }
                let size = NSSize(width: cgImage.width, height: cgImage.height)
                continuation.resume(returning: NSImage(cgImage: cgImage, size: size))
            }
        }
    }
}
