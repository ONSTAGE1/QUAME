#if canImport(ImageIO)
import Foundation
import ImageIO
import RosinaCatalogue

/// Reads EXIF metadata through Apple's ImageIO, which understands Canon CR3
/// (including the EOS R6 Mark II) and the other RAW formats macOS supports.
public struct ImageIOMetadataReader: MetadataReading {
    public init() {}

    public func readMetadata(at url: URL) -> PhotoMetadata? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any]
        else { return nil }

        var metadata = PhotoMetadata()
        var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        // EXIF orientations 5-8 are rotated by 90 degrees: report displayed size.
        if let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
           (5...8).contains(orientation) {
            swap(&width, &height)
        }
        metadata.pixelWidth = width
        metadata.pixelHeight = height

        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            metadata.cameraMake = Self.clean(tiff[kCGImagePropertyTIFFMake] as? String)
            metadata.cameraModel = Self.clean(tiff[kCGImagePropertyTIFFModel] as? String)
        }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                metadata.captureDate = Self.exifDateFormatter.date(from: text)
            }
            if let isoValues = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber] {
                metadata.iso = isoValues.first?.intValue
            }
            metadata.aperture = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
            metadata.shutterSpeed = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
            metadata.focalLength = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
            metadata.lensModel = Self.clean(exif[kCGImagePropertyExifLensModel] as? String)
        }
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let location = GPS.coordinate(
               latitude: (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
               latitudeRef: gps[kCGImagePropertyGPSLatitudeRef] as? String,
               longitude: (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue,
               longitudeRef: gps[kCGImagePropertyGPSLongitudeRef] as? String) {
            metadata.latitude = location.latitude
            metadata.longitude = location.longitude
        }
        if metadata.lensModel == nil,
           let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] {
            metadata.lensModel = Self.clean(aux[kCGImagePropertyExifAuxLensModel] as? String)
        }
        return metadata
    }

    private static func clean(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    private static let exifDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()
}
#endif
