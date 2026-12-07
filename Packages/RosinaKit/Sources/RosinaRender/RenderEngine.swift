#if canImport(CoreImage) && canImport(Vision)
import Foundation
import CoreImage
import CoreGraphics
import ImageIO
import RosinaDevelop

public struct RenderOptions: Sendable {
    /// Show the photograph without adjustments (geometry is still applied),
    /// for before/after comparison.
    public var bypassAdjustments = false
    /// Apply the user's crop. Disabled while the crop tool is open.
    public var applyCrop = true
    /// Tint the area covered by this mask so it can be seen.
    public var maskOverlayID: UUID?
    /// Tint the area a retouching tool will affect.
    public var retouchOverlay: RetouchOverlay?
    /// Skip rotation, perspective, straighten and crop, so the image matches
    /// the coordinates brush strokes are stored in.
    public var bypassGeometry = false
    public init() {}
}

public enum RenderError: Error, CustomStringConvertible {
    case cannotDecode(String)
    public var description: String {
        switch self {
        case .cannotDecode(let path): return "The image could not be decoded: \(path)"
        }
    }
}

/// Rosina's rendering engine. Decodes photographs (RAW included) and applies
/// `EditSettings` with Core Image on the GPU. Rendering is non-destructive:
/// the source file is only read.
///
/// Pipeline order: noise reduction → retouching (portrait, hair, fabric,
/// removal) → exposure and white balance (linear light) → colour lookup table → masks (local adjustments) → texture,
/// clarity, sharpening → subject light and background → geometry (flip, rotate, perspective, straighten,
/// crop) → vignette → grain.
public final class RenderEngine: @unchecked Sendable {
    public let context: CIContext
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private let cubeSize = 32
    let subjectMasks = SubjectMaskProvider()
    let faceLandmarks = FaceLandmarkProvider()

    public init() {
        context = CIContext(options: [.cacheIntermediates: false])
    }

    // MARK: Decoding

    /// Decodes a photograph, orientation corrected, with its origin at (0, 0).
    /// - Parameter maxDimension: when set, the image is reduced so its longest
    ///   edge is at most this many pixels and is rasterised once, which keeps
    ///   interactive editing fast. Pass `nil` for full resolution (export).
    public func loadSource(url: URL, isRaw: Bool, maxDimension: Int?) throws -> CIImage {
        var decoded: CIImage?
        if isRaw, let rawFilter = CIRAWFilter(imageURL: url) {
            if let maxDimension {
                let longest = max(rawFilter.nativeSize.width, rawFilter.nativeSize.height)
                if longest > CGFloat(maxDimension) {
                    rawFilter.scaleFactor = Float(CGFloat(maxDimension) / longest)
                }
            }
            decoded = rawFilter.outputImage
        }
        if decoded == nil {
            decoded = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }
        guard var image = decoded, !image.extent.isInfinite, !image.extent.isEmpty else {
            throw RenderError.cannotDecode(url.path)
        }
        image = normalised(image)
        guard let maxDimension else { return image }

        let longest = max(image.extent.width, image.extent.height)
        if longest > CGFloat(maxDimension) {
            image = normalised(image.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: CGFloat(maxDimension) / longest, kCIInputAspectRatioKey: 1.0,
            ]))
        }
        // Rasterise the proxy in half-float linear light so highlight detail
        // above white survives for the exposure and highlight controls.
        let bounds = image.extent.integral
        guard let raster = context.createCGImage(image, from: bounds, format: .RGBAh, colorSpace: workingSpace) else {
            throw RenderError.cannotDecode(url.path)
        }
        return CIImage(cgImage: raster)
    }

    // MARK: Rendering

    /// Applies edit settings to a decoded source image.
    /// - Parameter cacheKey: identifies the photograph so subject and people
    ///   masks are computed only once per photograph.
    public func render(source: CIImage, settings: EditSettings, options: RenderOptions = RenderOptions(),
                       cacheKey: String? = nil) -> CIImage {
        var image = normalised(source)
        if !options.bypassAdjustments && !LensMath.isIdentity(settings) {
            image = applyLensCorrections(image, settings: settings)
        }
        let extent = image.extent
        // Spatial radii are defined for a 2560-pixel image and scale with size.
        let scale = Double(max(extent.width, extent.height)) / 2560

        if !options.bypassAdjustments {
            let noise = settings[.noiseReduction]
            if noise > 0 {
                image = image.applyingFilter("CINoiseReduction", parameters: [
                    "inputNoiseLevel": noise / 100 * 0.08, "inputSharpness": 0.4,
                ]).cropped(to: extent)
            }

            if !settings.spots.isEmpty {
                image = applySpots(image, spots: settings.spots)
            }

            var retouchOverlayMask: CIImage?
            if !settings.retouch.isDefault || options.retouchOverlay != nil {
                let retouched = applyRetouch(image, retouch: settings.retouch, scale: scale, cacheKey: cacheKey,
                                             overlay: options.retouchOverlay)
                image = retouched.image
                retouchOverlayMask = retouched.overlay
            }

            image = applyGains(image, exposure: settings[.exposure], temperature: settings[.temperature],
                               tint: settings[.tint])

            let transform = ColorTransform(settings)
            if !transform.isIdentity {
                image = applyCube(image, data: transform.cube(size: cubeSize))
            }

            var overlay: CIImage?
            for mask in settings.masks where mask.isEnabled {
                guard let maskImage = maskImage(for: mask, base: image, cacheKey: cacheKey) else { continue }
                var local = applyGains(image, exposure: mask.adjustmentSettings[.exposure],
                                       temperature: mask.adjustmentSettings[.temperature],
                                       tint: mask.adjustmentSettings[.tint])
                let localTransform = ColorTransform(mask.adjustmentSettings)
                if !localTransform.isIdentity {
                    local = applyCube(local, data: localTransform.cube(size: cubeSize))
                }
                image = blend(local, over: image, mask: maskImage)
                if mask.id == options.maskOverlayID { overlay = maskImage }
            }

            image = applyLocalContrast(image, amount: settings[.texture] / 100, radius: 4 * scale, strength: 0.7)
            image = applyLocalContrast(image, amount: settings[.clarity] / 100, radius: 40 * scale, strength: 0.45)
            let sharpening = settings[.sharpening]
            if sharpening > 0 {
                image = image.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                    kCIInputRadiusKey: settings[.sharpenRadius] * 1.6 * scale,
                    kCIInputIntensityKey: sharpening / 100 * 0.9,
                ]).cropped(to: extent)
            }

            if !settings.retouch.isDefault || options.retouchOverlay == .subject {
                let staged = applyBackground(image, retouch: settings.retouch, scale: scale, cacheKey: cacheKey,
                                             overlay: options.retouchOverlay)
                image = staged.image
                if let mask = staged.overlay { retouchOverlayMask = mask }
            }
            if overlay == nil { overlay = retouchOverlayMask }

            if let overlay {
                let red = CIImage(color: CIColor(red: 1, green: 0.12, blue: 0.1)).cropped(to: extent)
                let tinted = red.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: image, kCIInputTimeKey: 0.45,
                ])
                image = blend(tinted, over: image, mask: overlay)
            }
        }

        if !options.bypassGeometry {
            image = applyGeometry(image, settings: settings, applyCrop: options.applyCrop)
        }

        if !options.bypassAdjustments {
            image = applyVignette(image, amount: settings[.vignette] / 100, midpoint: settings[.vignetteMidpoint] / 100)
            image = applyGrain(image, amount: settings[.grain] / 100, scale: scale)
        }
        return image
    }

    /// Renders to an 8-bit sRGB bitmap for display.
    public func renderCGImage(source: CIImage, settings: EditSettings, options: RenderOptions = RenderOptions(),
                              cacheKey: String? = nil) -> CGImage? {
        let image = render(source: source, settings: settings, options: options, cacheKey: cacheKey)
        return context.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: sRGB)
    }

    // MARK: Stages

    func normalised(_ image: CIImage) -> CIImage {
        let origin = image.extent.origin
        if origin == .zero { return image }
        return image.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }

    private func applyGains(_ image: CIImage, exposure: Double, temperature: Double, tint: Double) -> CIImage {
        guard exposure != 0 || temperature != 0 || tint != 0 else { return image }
        let gains = ExposureWhiteBalance.gains(exposure: exposure, temperature: temperature, tint: tint)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(gains.r), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(gains.g), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(gains.b), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
    }

    private func applyCube(_ image: CIImage, data: [Float]) -> CIImage {
        let bytes = data.withUnsafeBufferPointer { Data(buffer: $0) }
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": cubeSize, "inputCubeData": bytes, "inputColorSpace": sRGB,
        ])
    }

    private func blend(_ foreground: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
        foreground.applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask,
        ]).cropped(to: background.extent)
    }

    /// Positive amounts add local contrast at the given radius; negative amounts soften.
    private func applyLocalContrast(_ image: CIImage, amount: Double, radius: Double, strength: Double) -> CIImage {
        guard amount != 0 else { return image }
        let extent = image.extent
        if amount > 0 {
            return image.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: radius, kCIInputIntensityKey: amount * strength,
            ]).cropped(to: extent)
        }
        let blurred = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius * 0.5])
            .cropped(to: extent)
        return image.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: blurred, kCIInputTimeKey: -amount * 0.6,
        ]).cropped(to: extent)
    }

    private func maskImage(for mask: Mask, base: CIImage, cacheKey: String?) -> CIImage? {
        let extent = base.extent
        let width = Double(extent.width), height = Double(extent.height)
        var image: CIImage?
        var invert = mask.isInverted

        switch mask.kind {
        case .linearGradient:
            // Core Image's origin is bottom-left; mask geometry is top-left.
            let points = MaskMath.linearGradientPoints(mask: mask, width: width, height: height)
            image = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: CGFloat(points.full.x), y: CGFloat(height - points.full.y)),
                "inputPoint1": CIVector(x: CGFloat(points.none.x), y: CGFloat(height - points.none.y)),
                "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            ])?.outputImage?.cropped(to: extent)
        case .radialGradient:
            let circle = MaskMath.radialGradient(mask: mask, width: width, height: height)
            image = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: CGFloat(circle.centre.x), y: CGFloat(height - circle.centre.y)),
                "inputRadius0": circle.innerRadius, "inputRadius1": max(circle.outerRadius, circle.innerRadius + 0.5),
                "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            ])?.outputImage?.cropped(to: extent)
        case .luminanceRange, .colorRange:
            if let cube = MaskMath.weightCube(mask: mask, size: cubeSize) {
                image = applyCube(base, data: cube)
            }
        case .subject, .background:
            image = subjectMasks.mask(.subject, for: base, context: context, cacheKey: cacheKey)
            if mask.kind == .background { invert.toggle() }
        case .brush:
            let feather = CGFloat(mask.parameter("feather") * 0.02 * max(width, height))
            image = MaskRasteriser.rasterise(mask.brushShapes, extent: extent, feather: feather)
        case .people:
            image = subjectMasks.mask(.people, for: base, context: context, cacheKey: cacheKey)
        }

        guard var result = image else { return nil }
        if invert { result = result.applyingFilter("CIColorInvert") }
        return result
    }

    private func applyGeometry(_ input: CIImage, settings: EditSettings, applyCrop: Bool) -> CIImage {
        var image = input
        if settings.flipHorizontal {
            image = normalised(image.transformed(by: CGAffineTransform(scaleX: -1, y: 1)))
        }
        if settings.flipVertical {
            image = normalised(image.transformed(by: CGAffineTransform(scaleX: 1, y: -1)))
        }
        let turns = ((settings.quarterTurns % 4) + 4) % 4
        if turns != 0 {
            // Core Image's y axis points up, so a negative angle turns clockwise.
            image = normalised(image.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2)))
        }

        let vertical = settings[.perspectiveVertical], horizontal = settings[.perspectiveHorizontal]
        if vertical != 0 || horizontal != 0 {
            let width = image.extent.width, height = image.extent.height
            let quad = Geometry.perspectiveQuad(vertical: vertical, horizontal: horizontal)
            func vector(_ point: MaskMath.Point) -> CIVector {
                CIVector(x: CGFloat(point.x) * width, y: CGFloat(1 - point.y) * height)
            }
            image = image.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": vector(quad.topLeft), "inputTopRight": vector(quad.topRight),
                "inputBottomRight": vector(quad.bottomRight), "inputBottomLeft": vector(quad.bottomLeft),
            ])
            let inner = Geometry.perspectiveInnerRect(vertical: vertical, horizontal: horizontal)
            image = normalised(image.cropped(to: rect(inner, width: width, height: height)))
        }

        let angle = settings[.straighten]
        if angle != 0 {
            let width = image.extent.width, height = image.extent.height
            let fit = CGFloat(Geometry.inscribedScale(width: Double(width), height: Double(height), degrees: angle))
            let rotation = CGAffineTransform(translationX: -width / 2, y: -height / 2)
                .concatenating(CGAffineTransform(rotationAngle: -CGFloat(angle) * .pi / 180))
            let inside = CGRect(x: -width * fit / 2, y: -height * fit / 2, width: width * fit, height: height * fit)
            image = normalised(image.transformed(by: rotation).cropped(to: inside.integral))
        }

        if applyCrop && !settings.crop.isFull {
            let crop = rect(settings.crop.clamped, width: image.extent.width, height: image.extent.height)
            image = normalised(image.cropped(to: crop))
        }
        return image
    }

    /// Converts a normalised top-left rectangle to Core Image coordinates.
    private func rect(_ crop: CropRect, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: CGFloat(crop.x) * width, y: CGFloat(1 - crop.y - crop.height) * height,
               width: CGFloat(crop.width) * width, height: CGFloat(crop.height) * height).integral
    }

    /// Lightens (positive) or darkens (negative) towards the corners.
    private func applyVignette(_ image: CIImage, amount: Double, midpoint: Double) -> CIImage {
        guard amount != 0 else { return image }
        let extent = image.extent
        let halfDiagonal = Double(hypot(extent.width, extent.height)) / 2
        guard let falloff = CIFilter(name: "CIRadialGradient", parameters: [
            kCIInputCenterKey: CIVector(x: extent.midX, y: extent.midY),
            "inputRadius0": halfDiagonal * (0.15 + 0.6 * midpoint), "inputRadius1": halfDiagonal * 1.05,
            "inputColor0": CIColor.black, "inputColor1": CIColor.white,
        ])?.outputImage?.cropped(to: extent) else { return image }
        let adjusted = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: amount * 1.6])
        return blend(adjusted, over: image, mask: falloff)
    }

    private func applyGrain(_ image: CIImage, amount: Double, scale: Double) -> CIImage {
        guard amount > 0, let random = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        let extent = image.extent
        let strength = CGFloat(amount * 0.35)
        let size = CGFloat(max(1, 1.4 * scale))
        // Grey noise centred on 0.5, which is neutral for an overlay blend.
        let noise = random
            .transformed(by: CGAffineTransform(scaleX: size, y: size))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.5 - strength / 2, y: 0.5 - strength / 2, z: 0.5 - strength / 2, w: 1),
            ])
            .cropped(to: extent)
        return noise.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: extent)
    }

    // MARK: Lens corrections

    /// Radial warp: output at normalised radius r samples r × (1 + k r²).
    /// Written in Core Image's kernel language, which is deprecated but still
    /// supported; it needs no separate Metal build step.
    private static let distortionKernel: CIWarpKernel? = CIWarpKernel(source: """
        kernel vec2 rosinaRadialDistortion(vec2 centre, float halfDiagonal, float k, float fill) {
            vec2 d = (destCoord() - centre) / halfDiagonal * fill;
            float rr = dot(d, d);
            return centre + d * (1.0 + k * rr) * halfDiagonal;
        }
        """)

    func applyLensCorrections(_ input: CIImage, settings: EditSettings) -> CIImage {
        var image = input
        let extent = image.extent
        let centre = CIVector(x: extent.midX, y: extent.midY)
        let halfDiagonal = hypot(extent.width, extent.height) / 2

        let k = LensMath.distortionCoefficient(settings[.lensDistortion])
        if k != 0, let kernel = Self.distortionKernel {
            let fill = LensMath.fillScale(k: k)
            image = kernel.apply(extent: extent, roiCallback: { _, rect in
                rect.insetBy(dx: -rect.width * 0.25 - 64, dy: -rect.height * 0.25 - 64)
            }, image: image.clampedToExtent(), arguments: [centre, halfDiagonal, k, fill])?.cropped(to: extent) ?? image
        }

        let redScale = LensMath.fringeScale(settings[.fringeRedCyan])
        let blueScale = LensMath.fringeScale(settings[.fringeBlueYellow])
        if redScale != 1 || blueScale != 1 {
            func only(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, alpha: CGFloat) -> CIImage {
                image.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
                ])
            }
            func scaledAboutCentre(_ channel: CIImage, _ factor: Double) -> CIImage {
                guard factor != 1 else { return channel }
                let transform = CGAffineTransform(translationX: extent.midX, y: extent.midY)
                    .scaledBy(x: CGFloat(factor), y: CGFloat(factor))
                    .translatedBy(x: -extent.midX, y: -extent.midY)
                return channel.clampedToExtent().transformed(by: transform).cropped(to: extent)
            }
            // Green stays put; red and blue are scaled slightly to line up with it.
            let green = only(0, 1, 0, alpha: 1)
            let red = scaledAboutCentre(only(1, 0, 0, alpha: 0), redScale)
            let blue = scaledAboutCentre(only(0, 0, 1, alpha: 0), blueScale)
            image = red.applyingFilter("CIAdditionCompositing", parameters: [
                kCIInputBackgroundImageKey: blue.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: green]),
            ]).cropped(to: extent)
        }

        let vignetting = settings[.lensVignetting]
        if vignetting != 0 {
            image = applyVignette(image, amount: vignetting / 100 * 0.7, midpoint: settings[.lensVignettingMidpoint] / 100)
        }
        return image
    }
}
#endif
