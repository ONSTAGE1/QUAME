#if canImport(CoreImage) && canImport(Vision)
import Foundation
import CoreImage
import Vision

/// Produces subject and people masks on device with Apple's Vision
/// framework. Results are cached per photograph.
final class SubjectMaskProvider: @unchecked Sendable {
    enum Kind: String {
        case subject, people
    }

    private let cache = NSCache<NSString, CIImage>()
    private let analysisSize: CGFloat = 1536

    /// Returns a grey-scale mask the size of `image` (white = selected), or
    /// `nil` when nothing was found or the analysis failed.
    func mask(_ kind: Kind, for image: CIImage, context: CIContext, cacheKey: String?) -> CIImage? {
        let key = cacheKey.map { "\($0)|\(kind.rawValue)" as NSString }
        var mask = key.flatMap { cache.object(forKey: $0) }
        if mask == nil {
            mask = analyse(kind, image: image, context: context)
            if let key, let mask { cache.setObject(mask, forKey: key) }
        }
        guard let mask, mask.extent.width > 0, mask.extent.height > 0 else { return nil }
        let scaleX = image.extent.width / mask.extent.width
        let scaleY = image.extent.height / mask.extent.height
        return mask.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY)).cropped(to: image.extent)
    }

    /// The people matte for one area of the photograph (normally around a
    /// head), analysed at close to full resolution so single hairs, which
    /// vanish when the whole photograph is reduced, show as partial coverage.
    /// Returned in the photograph's coordinates, covering `area` only.
    func detailedPeopleMask(for image: CIImage, in area: CGRect, context: CIContext, cacheKey: String?) -> CIImage? {
        let area = area.intersection(image.extent).integral
        guard area.width >= 32, area.height >= 32 else { return nil }
        let key = cacheKey.map { "\($0)|people-detail|\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))" as NSString }
        var mask = key.flatMap { cache.object(forKey: $0) }
        if mask == nil {
            let crop = image.cropped(to: area).transformed(by: CGAffineTransform(translationX: -area.minX, y: -area.minY))
            mask = analyse(.people, image: crop, context: context)
            if let key, let mask { cache.setObject(mask, forKey: key) }
        }
        guard let mask, mask.extent.width > 0, mask.extent.height > 0 else { return nil }
        return mask
            .transformed(by: CGAffineTransform(scaleX: area.width / mask.extent.width, y: area.height / mask.extent.height))
            .transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY))
            .cropped(to: area)
    }

    private func analyse(_ kind: Kind, image: CIImage, context: CIContext) -> CIImage? {
        let longest = max(image.extent.width, image.extent.height)
        let scale = min(1, analysisSize / longest)
        let reduced = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let bitmap = context.createCGImage(reduced, from: reduced.extent.integral) else { return nil }
        let handler = VNImageRequestHandler(cgImage: bitmap, options: [:])
        var buffer: CVPixelBuffer?
        do {
            switch kind {
            case .people:
                let request = VNGeneratePersonSegmentationRequest()
                request.qualityLevel = .accurate
                request.outputPixelFormat = kCVPixelFormatType_OneComponent8
                try handler.perform([request])
                buffer = request.results?.first?.pixelBuffer
            case .subject:
                let request = VNGenerateForegroundInstanceMaskRequest()
                try handler.perform([request])
                if let result = request.results?.first {
                    buffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
                }
            }
        } catch {
            return nil
        }
        guard let buffer else { return nil }
        let mask = CIImage(cvPixelBuffer: buffer)
        let origin = mask.extent.origin
        return mask.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }
}
#endif
