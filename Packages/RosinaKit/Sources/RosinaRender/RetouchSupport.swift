#if canImport(CoreImage) && canImport(Vision)
import Foundation
import CoreImage
import CoreGraphics
import Vision
import RosinaDevelop

/// Finds facial landmarks with Apple's Vision framework, on this Mac.
/// Results are cached per photograph.
final class FaceLandmarkProvider: @unchecked Sendable {
    private final class Box {
        let faces: [FaceLandmarks]
        init(_ faces: [FaceLandmarks]) { self.faces = faces }
    }

    private let cache = NSCache<NSString, Box>()
    private let analysisSize: CGFloat = 1536

    func faces(in image: CIImage, context: CIContext, cacheKey: String?) -> [FaceLandmarks] {
        let key = cacheKey.map { "\($0)|faces" as NSString }
        if let key, let cached = cache.object(forKey: key) { return cached.faces }
        let faces = detect(in: image, context: context)
        if let key { cache.setObject(Box(faces), forKey: key) }
        return faces
    }

    private func detect(in image: CIImage, context: CIContext) -> [FaceLandmarks] {
        let longest = max(image.extent.width, image.extent.height)
        let scale = min(1, analysisSize / longest)
        let reduced = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let bitmap = context.createCGImage(reduced, from: reduced.extent.integral) else { return [] }
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: bitmap, options: [:])
        guard (try? handler.perform([request])) != nil, let observations = request.results else { return [] }

        let size = CGSize(width: bitmap.width, height: bitmap.height)
        // Vision's origin is bottom-left; Rosina's geometry is top-left and normalised.
        func points(_ region: VNFaceLandmarkRegion2D?) -> [MaskMath.Point] {
            guard let region else { return [] }
            return region.pointsInImage(imageSize: size).map {
                MaskMath.Point(x: Double($0.x / size.width), y: Double(1 - $0.y / size.height))
            }
        }
        return observations.compactMap { observation in
            guard let landmarks = observation.landmarks else { return nil }
            let box = observation.boundingBox
            return FaceLandmarks(
                box: CropRect(x: Double(box.minX), y: Double(1 - box.maxY), width: Double(box.width), height: Double(box.height)),
                contour: points(landmarks.faceContour),
                leftEye: points(landmarks.leftEye), rightEye: points(landmarks.rightEye),
                leftBrow: points(landmarks.leftEyebrow), rightBrow: points(landmarks.rightEyebrow),
                outerLips: points(landmarks.outerLips), innerLips: points(landmarks.innerLips),
                nose: points(landmarks.nose))
        }
    }
}

/// Draws mask shapes into a grey-scale image.
enum MaskRasteriser {
    /// - Parameters:
    ///   - extent: the image the mask is for (origin at zero).
    ///   - feather: edge softness in pixels of `extent`.
    static func rasterise(_ shapes: [MaskShape], extent: CGRect, feather: CGFloat) -> CIImage? {
        guard !shapes.isEmpty, extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, 1024 / max(extent.width, extent.height))
        let width = max(Int(extent.width * scale), 1), height = max(Int(extent.height * scale), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Flip so shape coordinates can use a top-left origin.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        let w = CGFloat(width), h = CGFloat(height)
        func pixel(_ p: MaskMath.Point) -> CGPoint { CGPoint(x: CGFloat(p.x) * w, y: CGFloat(p.y) * h) }

        for shape in shapes {
            switch shape {
            case .polygon(let points, let subtract):
                guard points.count >= 3 else { continue }
                context.setFillColor(gray: subtract ? 0 : 1, alpha: 1)
                context.beginPath()
                context.addLines(between: points.map(pixel))
                context.closePath()
                context.fillPath()
            case .ellipse(let center, let radiusX, let radiusY, let subtract):
                context.setFillColor(gray: subtract ? 0 : 1, alpha: 1)
                context.fillEllipse(in: CGRect(x: CGFloat(center.x - radiusX) * w, y: CGFloat(center.y - radiusY) * h,
                                               width: CGFloat(radiusX * 2) * w, height: CGFloat(radiusY * 2) * h))
            case .stroke(let points, let radius), .eraseStroke(let points, let radius):
                guard let first = points.first else { continue }
                let r = CGFloat(radius) * max(w, h)
                let tone: CGFloat = shape.isSubtracting ? 0 : 1
                if points.count == 1 {
                    context.setFillColor(gray: tone, alpha: 1)
                    let c = pixel(first)
                    context.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                } else {
                    context.setStrokeColor(gray: tone, alpha: 1)
                    context.setLineWidth(r * 2)
                    context.setLineCap(.round)
                    context.setLineJoin(.round)
                    context.beginPath()
                    context.addLines(between: points.map(pixel))
                    context.strokePath()
                }
            }
        }
        guard let bitmap = context.makeImage() else { return nil }
        // No colour management: the grey values are mask weights, not colours.
        let mask = CIImage(cgImage: bitmap, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(scaleX: extent.width / w, y: extent.height / h))
        guard feather > 0 else { return mask.cropped(to: extent) }
        return mask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: feather])
            .cropped(to: extent)
    }
}
#endif
