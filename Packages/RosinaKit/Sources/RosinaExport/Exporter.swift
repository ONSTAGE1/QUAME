#if canImport(CoreImage)
import Foundation
import CoreImage
import CoreGraphics
import CoreText
import ImageIO
import RosinaCatalogue
import RosinaDevelop
import RosinaRender

public struct ExportItem: Sendable {
    public var photo: PhotoRecord
    public var settings: EditSettings
    public init(photo: PhotoRecord, settings: EditSettings) {
        self.photo = photo
        self.settings = settings
    }
}

public struct ExportProgress: Sendable {
    public var completed: Int
    public var total: Int
    public var currentFileName: String
}

public struct ExportedFile: Sendable, Equatable {
    public var photoID: Int64
    public var path: String
}

public struct ExportSummary: Sendable {
    public var exportedPaths: [String] = []
    /// Each written file with the photograph it came from.
    public var exported: [ExportedFile] = []
    public var failures: [(fileName: String, reason: String)] = []
    public var wasCancelled = false

    public init() {}
}

/// Renders edited photographs to new files. It writes only to paths chosen by
/// `ExportPlanner`, which never returns an original photograph or an existing file.
public final class Exporter: @unchecked Sendable {
    private let engine: RenderEngine

    public init(engine: RenderEngine) {
        self.engine = engine
    }

    /// - Parameter protectedPaths: every original photograph in the catalogue.
    public func export(items: [ExportItem], settings: ExportSettings, protectedPaths: Set<String>,
                       progress: (ExportProgress) -> Void = { _ in },
                       isCancelled: () -> Bool = { false }) -> ExportSummary {
        var summary = ExportSummary()
        var reserved = Set<String>()
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(atPath: settings.outputFolder, withIntermediateDirectories: true)
        } catch {
            summary.failures.append(("Output folder", "Cannot create \(settings.outputFolder): \(error.localizedDescription)"))
            return summary
        }

        for (index, item) in items.enumerated() {
            if isCancelled() {
                summary.wasCancelled = true
                break
            }
            let original = item.photo.originalURL
            let context = NamingContext(originalName: original.deletingPathExtension().lastPathComponent,
                                        sequence: index + 1, captureDate: item.photo.captureDate,
                                        rating: item.photo.rating, camera: item.photo.cameraModel)
            let baseName = NamingTemplate.render(settings.namingTemplate, context: context)
            let destination = ExportPlanner.destination(
                folder: settings.outputFolder, baseName: baseName, fileExtension: settings.format.fileExtension,
                reserved: reserved, protectedPaths: protectedPaths.union([item.photo.originalPath]),
                exists: { fileManager.fileExists(atPath: $0) })
            reserved.insert(destination)
            do {
                try autoreleasepool {
                    try write(item, to: URL(fileURLWithPath: destination), settings: settings)
                }
                summary.exportedPaths.append(destination)
                summary.exported.append(ExportedFile(photoID: item.photo.id, path: destination))
            } catch {
                summary.failures.append((item.photo.fileName, String(describing: error)))
            }
            progress(ExportProgress(completed: index + 1, total: items.count, currentFileName: item.photo.fileName))
        }
        return summary
    }

    private struct WriteError: Error, CustomStringConvertible {
        let description: String
    }

    private func write(_ item: ExportItem, to destination: URL, settings: ExportSettings) throws {
        let source = try engine.loadSource(url: item.photo.originalURL, isRaw: item.photo.isRaw, maxDimension: nil)
        var image = engine.render(source: source, settings: item.settings)

        if let longEdge = settings.longEdge, longEdge > 0 {
            let longest = max(image.extent.width, image.extent.height)
            if longest > CGFloat(longEdge) {
                image = image.applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: CGFloat(longEdge) / longest, kCIInputAspectRatioKey: 1.0,
                ])
            }
        }
        if (settings.longEdge ?? 0) <= 0, settings.upscaleFactor == 2 {
            let enlarged = image.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: 2.0, kCIInputAspectRatioKey: 1.0,
            ])
            image = enlarged.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: 1.5, kCIInputIntensityKey: 0.35,
            ]).cropped(to: enlarged.extent)
        }
        if !settings.watermarkText.trimmingCharacters(in: .whitespaces).isEmpty {
            image = applyWatermark(image, text: settings.watermarkText, opacity: settings.watermarkOpacity)
        }

        let colorSpaceName: CFString
        switch settings.colorSpace {
        case .sRGB: colorSpaceName = CGColorSpace.sRGB
        case .adobeRGB: colorSpaceName = CGColorSpace.adobeRGB1998
        case .proPhotoRGB: colorSpaceName = CGColorSpace.rommrgb
        }
        guard let colorSpace = CGColorSpace(name: colorSpaceName) else {
            throw WriteError(description: "Colour space unavailable")
        }
        let deep = settings.sixteenBit && settings.format != .jpeg
        guard let bitmap = engine.context.createCGImage(image, from: image.extent.integral,
                                                        format: deep ? .RGBA16 : .RGBA8, colorSpace: colorSpace) else {
            throw WriteError(description: "Rendering failed")
        }

        let type: CFString
        switch settings.format {
        case .jpeg: type = "public.jpeg" as CFString
        case .tiff: type = "public.tiff" as CFString
        case .png: type = "public.png" as CFString
        }
        // Write to a temporary name first, then move into place. `moveItem`
        // refuses to replace an existing file, a final guard against overwriting.
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".rosina-export-\(UUID().uuidString).tmp")
        guard let writer = CGImageDestinationCreateWithURL(temporary as CFURL, type, 1, nil) else {
            throw WriteError(description: "Cannot create \(destination.lastPathComponent)")
        }
        var properties = metadata(from: item.photo.originalURL)
        properties[kCGImagePropertyDPIWidth] = settings.dpi
        properties[kCGImagePropertyDPIHeight] = settings.dpi
        properties[kCGImagePropertyOrientation] = 1
        if settings.format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(settings.quality, 0), 1)
        }
        CGImageDestinationAddImage(writer, bitmap, properties as CFDictionary)
        guard CGImageDestinationFinalize(writer) else {
            try? FileManager.default.removeItem(at: temporary)
            throw WriteError(description: "Writing \(destination.lastPathComponent) failed")
        }
        do {
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// Camera, exposure, GPS and IPTC metadata copied from the original.
    private func metadata(from url: URL) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [:] }
        var result: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
            if let value = all[key] { result[key] = value }
        }
        if var tiff = all[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = nil
            tiff[kCGImagePropertyTIFFXResolution] = nil
            tiff[kCGImagePropertyTIFFYResolution] = nil
            result[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = result[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            // The exported pixels have new dimensions.
            exif[kCGImagePropertyExifPixelXDimension] = nil
            exif[kCGImagePropertyExifPixelYDimension] = nil
            result[kCGImagePropertyExifDictionary] = exif
        }
        return result
    }

    /// Draws white text in the bottom-right corner.
    private func applyWatermark(_ image: CIImage, text: String, opacity: Double) -> CIImage {
        let extent = image.extent
        let fontSize = max(extent.width, extent.height) * 0.022
        let font = CTFontCreateWithName("Helvetica Neue" as CFString, fontSize, nil)
        let color = CGColor(red: 1, green: 1, blue: 1, alpha: CGFloat(min(max(opacity, 0), 1)))
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        guard let label = CIFilter(name: "CIAttributedTextImageGenerator", parameters: [
            "inputText": attributed, "inputScaleFactor": 1.0,
        ])?.outputImage else { return image }
        let margin = fontSize * 1.2
        let positioned = label.transformed(by: CGAffineTransform(
            translationX: extent.maxX - label.extent.width - margin - label.extent.origin.x,
            y: extent.minY + margin - label.extent.origin.y))
        return positioned.applyingFilter("CISourceOverCompositing", parameters: [
            kCIInputBackgroundImageKey: image,
        ]).cropped(to: extent)
    }
}
#endif
