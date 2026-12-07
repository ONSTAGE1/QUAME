#if canImport(Vision) && canImport(ImageIO)
import Foundation
import CoreGraphics
import ImageIO
import Vision

/// Measures one photograph on this Mac: decodes it, runs the pixel analysis
/// and uses Apple's Vision framework to find faces, eyes and the main subject.
/// Nothing leaves the machine and the original is only read.
public final class CullingAnalyzer: @unchecked Sendable {
    /// Longest edge, in pixels, of the image that is analysed.
    public static let analysisSize = 2048

    public init() {}

    public func analyze(url: URL) -> ImageAnalysis? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.analysisSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let luma = Self.lumaImage(from: image) else { return nil }

        let sharpness = PixelAnalysis.sharpness(luma)
        let exposure = PixelAnalysis.exposure(luma)
        var analysis = ImageAnalysis(
            sharpness: sharpness,
            motionBlur: PixelAnalysis.motionBlur(sharpness: sharpness, coherence: PixelAnalysis.gradientCoherence(luma)),
            meanLuminance: exposure.mean,
            clippedHighlights: exposure.clippedHighlights,
            clippedShadows: exposure.clippedShadows,
            hash: PixelAnalysis.differenceHash(luma))

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        analysis.faces = Self.faces(handler: handler, image: image, luma: luma)
        if analysis.faces.isEmpty {
            analysis.subjectBounds = Self.salientRegion(handler: handler)
        }
        return analysis
    }

    /// Draws the image into an 8-bit grey buffer.
    static func lumaImage(from image: CGImage) -> LumaImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let colorSpace = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? LumaImage(width: width, height: height, pixels: pixels) : nil
    }

    /// Vision rectangles have their origin bottom-left; Rosina uses top-left.
    private static func topLeft(_ box: CGRect) -> NormalizedRect {
        NormalizedRect(x: Double(box.minX), y: Double(1 - box.maxY), width: Double(box.width), height: Double(box.height))
    }

    private static func faces(handler: VNImageRequestHandler, image: CGImage, luma: LumaImage) -> [FaceMetrics] {
        let landmarksRequest = VNDetectFaceLandmarksRequest()
        guard (try? handler.perform([landmarksRequest])) != nil,
              let observations = landmarksRequest.results, !observations.isEmpty else { return [] }

        var qualities: [UUID: Double] = [:]
        let qualityRequest = VNDetectFaceCaptureQualityRequest()
        qualityRequest.inputFaceObservations = observations
        if (try? handler.perform([qualityRequest])) != nil {
            for observation in qualityRequest.results ?? [] {
                if let quality = observation.faceCaptureQuality { qualities[observation.uuid] = Double(quality) }
            }
        }

        return observations.map { observation in
            let bounds = topLeft(observation.boundingBox)
            // Landmark points are normalised to the face box; scale them to
            // pixels so the eye's proportions are measured correctly.
            let faceWidth = Double(observation.boundingBox.width) * Double(image.width)
            let faceHeight = Double(observation.boundingBox.height) * Double(image.height)
            func openness(_ region: VNFaceLandmarkRegion2D?) -> Double? {
                guard let region else { return nil }
                let points = region.normalizedPoints.map { (x: Double($0.x) * faceWidth, y: Double($0.y) * faceHeight) }
                return EyeGeometry.aspectRatio(points).map(EyeGeometry.openness(aspectRatio:))
            }
            let eyes = [openness(observation.landmarks?.leftEye), openness(observation.landmarks?.rightEye)].compactMap { $0 }
            return FaceMetrics(
                bounds: bounds,
                eyesOpen: eyes.min(),
                captureQuality: qualities[observation.uuid],
                yaw: observation.yaw?.doubleValue,
                roll: observation.roll?.doubleValue,
                sharpness: PixelAnalysis.sharpness(luma, in: bounds),
                meanLuminance: PixelAnalysis.meanLuminance(luma, in: bounds))
        }
    }

    private static func salientRegion(handler: VNImageRequestHandler) -> NormalizedRect? {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        guard (try? handler.perform([request])) != nil,
              let objects = request.results?.first?.salientObjects, !objects.isEmpty else { return nil }
        let union = objects.dropFirst().reduce(objects[0].boundingBox) { $0.union($1.boundingBox) }
        return topLeft(union)
    }
}
#endif
