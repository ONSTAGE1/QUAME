#if canImport(CoreImage) && canImport(Vision)
import Foundation
import CoreImage
import CoreGraphics
import RosinaDevelop

/// Which retouching mask to show as a tinted overlay.
public enum RetouchOverlay: Equatable, Sendable {
    case skin, hairBand, clothing, subject
    case brush(BrushLayer)
}

/// Portrait, Hair, Fabric and Magic Studio operations.
///
/// These use classical image processing (frequency separation, morphology,
/// normalised-convolution fill) guided by Apple Vision's face landmarks and
/// person/subject masks. No custom-trained model is involved.
extension RenderEngine {

    // MARK: Building blocks

    private func blur(_ image: CIImage, radius: Double) -> CIImage {
        guard radius > 0 else { return image }
        return image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
    }

    private func scaled(_ image: CIImage, by factor: CGFloat, alpha: CGFloat) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: factor, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: factor, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: factor, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
        ])
    }

    /// `base + amount × (plus − minus)`. With two blurs of different radius
    /// this removes a band of mid-sized detail while leaving both the broad
    /// shape and the finest texture (pores, weave) untouched.
    private func bandAdjust(_ base: CIImage, plus: CIImage, minus: CIImage, amount: Double) -> CIImage {
        let delta = scaled(minus, by: CGFloat(-amount), alpha: 0).applyingFilter("CIAdditionCompositing", parameters: [
            kCIInputBackgroundImageKey: scaled(plus, by: CGFloat(amount), alpha: 0),
        ])
        return delta.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: base])
            .cropped(to: base.extent)
    }

    private func morphology(_ image: CIImage, _ name: String, radius: Double) -> CIImage {
        image.clampedToExtent().applyingFilter(name, parameters: [kCIInputRadiusKey: max(radius, 1)])
            .cropped(to: image.extent)
    }

    /// Removes thin dark structures (closing) and thin bright ones (opening):
    /// stray hairs of either tone against their surroundings.
    private func removeThinStructures(_ image: CIImage, radius: Double) -> CIImage {
        let opened = morphology(morphology(image, "CIMorphologyMinimum", radius: radius), "CIMorphologyMaximum", radius: radius)
        let closed = morphology(morphology(opened, "CIMorphologyMaximum", radius: radius), "CIMorphologyMinimum", radius: radius)
        return blur(closed, radius: radius * 0.35)
    }

    /// Removes only small dark spots.
    private func closeDarkSpots(_ image: CIImage, radius: Double) -> CIImage {
        morphology(morphology(image, "CIMorphologyMaximum", radius: radius), "CIMorphologyMinimum", radius: radius)
    }

    private func maskBlend(_ foreground: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
        foreground.applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask,
        ]).cropped(to: background.extent)
    }

    private func multiplied(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: b]).cropped(to: a.extent)
    }

    private func inverted(_ mask: CIImage) -> CIImage { mask.applyingFilter("CIColorInvert") }

    /// Grows a mask outward by `radius` pixels (done at reduced size for speed).
    private func dilated(_ mask: CIImage, radius: Double) -> CIImage {
        let extent = mask.extent
        let reduce = min(1, 768 / max(extent.width, extent.height))
        let small = mask.transformed(by: CGAffineTransform(scaleX: reduce, y: reduce))
        let grown = small.clampedToExtent()
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(radius * Double(reduce), 1)])
            .cropped(to: small.extent)
        return grown.transformed(by: CGAffineTransform(scaleX: 1 / reduce, y: 1 / reduce)).cropped(to: extent)
    }

    /// Makes any partly covered pixel fully covered.
    private func hardened(_ mask: CIImage) -> CIImage {
        scaled(mask, by: 4, alpha: 1).applyingFilter("CIColorClamp")
    }

    /// Fills the masked area from its surroundings. The image is blurred at
    /// several sizes with the masked pixels left out (normalised convolution);
    /// finer results are laid over coarser ones so small holes stay detailed
    /// and large holes are still filled. The fill is smooth: it continues
    /// tone and colour, not texture or structure.
    private func filled(_ image: CIImage, mask: CIImage, scale: Double) -> CIImage {
        let extent = image.extent
        let clear = CIImage(color: CIColor.clear).cropped(to: extent)
        let hole = maskBlend(clear, over: image, mask: hardened(mask))    // premultiplied, alpha = 1 − mask
        var stacked: CIImage?
        for radius in [256.0, 64, 16, 4] {
            let level = blur(hole, radius: radius * scale)
            if let below = stacked {
                stacked = level.applyingFilter("CISourceOverCompositing", parameters: [kCIInputBackgroundImageKey: below])
            } else {
                stacked = level
            }
        }
        guard let stacked else { return image }
        let fill = stacked.applyingFilter("CIUnpremultiply").applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ]).cropped(to: extent)
        return maskBlend(fill, over: image, mask: mask)
    }

    private func colorAdjusted(_ image: CIImage, _ configure: (inout EditSettings) -> Void) -> CIImage {
        var settings = EditSettings()
        configure(&settings)
        var result = image
        let gains = ExposureWhiteBalance.gains(exposure: settings[.exposure], temperature: 0, tint: 0)
        if settings[.exposure] != 0 { result = scaled(result, by: CGFloat(gains.g), alpha: 1) }
        let transform = ColorTransform(settings)
        if !transform.isIdentity { result = applyRetouchCube(result, data: transform.cube(size: 32)) }
        return result
    }

    private func applyRetouchCube(_ image: CIImage, data: [Float]) -> CIImage {
        let bytes = data.withUnsafeBufferPointer { Data(buffer: $0) }
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": 32, "inputCubeData": bytes,
            "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB) as Any,
        ])
    }

    /// Weight of skin-like colour (warm hues with some, but not extreme, saturation).
    private func skinColorWeight(_ image: CIImage) -> CIImage {
        var mask = Mask(kind: .colorRange)
        mask.parameters = ["hue": 22, "width": 70, "minSaturation": 0.06]
        guard let cube = MaskMath.weightCube(mask: mask, size: 32) else { return image }
        return applyRetouchCube(image, data: cube)
    }

    private func strokeMask(_ strokes: [BrushStroke], extent: CGRect, feather: Double) -> CIImage? {
        let shapes = strokes.map { stroke in
            MaskShape.stroke(stroke.points.map { MaskMath.Point(x: $0.x, y: $0.y) }, radius: stroke.radius)
        }
        return MaskRasteriser.rasterise(shapes, extent: extent, feather: CGFloat(feather))
    }

    // MARK: Retouch stage

    /// Applies portrait, hair, fabric and removal retouching. Returns the
    /// retouched image and, when requested, the mask to show as an overlay.
    func applyRetouch(_ input: CIImage, retouch: RetouchSettings, scale: Double, cacheKey: String?,
                      overlay: RetouchOverlay?) -> (image: CIImage, overlay: CIImage?) {
        var image = input
        let extent = image.extent
        var overlayMask: CIImage?
        func value(_ id: RetouchID) -> Double { retouch[id] / 100 }

        let needsFaces = retouch.isActive(Retouching.portrait) || retouch.isActive(Retouching.hair)
            || value(.wrinkleReduction) > 0 || overlay == .skin || overlay == .hairBand || overlay == .clothing
        let faces = needsFaces ? faceLandmarks.faces(in: input, context: context, cacheKey: cacheKey) : []
        func regionMask(_ shapes: [MaskShape], feather: Double) -> CIImage? {
            MaskRasteriser.rasterise(shapes, extent: extent, feather: CGFloat(feather * scale))
        }

        // ---- Portrait ----
        var skinMask: CIImage?
        if !faces.isEmpty, let outline = regionMask(faces.flatMap(FaceGeometry.skinShapes), feather: 6) {
            skinMask = multiplied(outline, skinColorWeight(input))
        }
        if overlay == .skin { overlayMask = skinMask }

        if let skinMask {
            if value(.blemishRemoval) > 0 {
                let cleaned = closeDarkSpots(image, radius: 5 * scale)
                image = maskBlend(cleaned, over: image, mask: scaled(skinMask, by: CGFloat(value(.blemishRemoval)), alpha: 1))
            }
            if value(.facialHair) > 0 {
                let cleaned = removeThinStructures(image, radius: 1.3 * scale)
                image = maskBlend(cleaned, over: image, mask: scaled(skinMask, by: CGFloat(value(.facialHair)), alpha: 1))
            }
            if value(.skinSmoothing) > 0 {
                // Remove mid-sized unevenness; pores (finer than the small blur) survive.
                let smoothed = bandAdjust(image, plus: blur(image, radius: 14 * scale),
                                          minus: blur(image, radius: 2.5 * scale), amount: value(.skinSmoothing) * 0.85)
                image = maskBlend(smoothed, over: image, mask: skinMask)
            }
            if value(.skinTone) > 0 {
                let amount = value(.skinTone)
                let evened = colorAdjusted(image) {
                    $0[.hsl(.red, .saturation)] = -30 * amount
                    $0[.hsl(.red, .hue)] = 12 * amount
                    $0[.hsl(.magenta, .saturation)] = -30 * amount
                }
                image = maskBlend(evened, over: image, mask: skinMask)
            }
            if value(.shineReduction) > 0 {
                let amount = value(.shineReduction)
                let matte = colorAdjusted(image) {
                    $0[.highlights] = -85 * amount
                    $0[.whites] = -40 * amount
                }
                image = maskBlend(matte, over: image, mask: skinMask)
            }
        }
        if !faces.isEmpty {
            if value(.underEye) > 0, let mask = regionMask(faces.flatMap(FaceGeometry.underEyeShapes), feather: 7) {
                let amount = value(.underEye)
                let lifted = colorAdjusted(image) {
                    $0[.exposure] = 0.35 * amount
                    $0[.shadows] = 35 * amount
                    $0[.hsl(.blue, .saturation)] = -40 * amount
                    $0[.hsl(.purple, .saturation)] = -40 * amount
                }
                image = maskBlend(lifted, over: image, mask: mask)
            }
            if value(.eyeEnhancement) > 0, let mask = regionMask(faces.flatMap(FaceGeometry.eyeShapes), feather: 2) {
                let amount = value(.eyeEnhancement)
                var bright = colorAdjusted(image) {
                    $0[.exposure] = 0.25 * amount
                    $0[.contrast] = 20 * amount
                }
                bright = bright.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                    kCIInputRadiusKey: 3 * scale, kCIInputIntensityKey: 0.8 * amount,
                ]).cropped(to: extent)
                image = maskBlend(bright, over: image, mask: mask)
            }
            if value(.teethWhitening) > 0, let mask = regionMask(faces.flatMap(FaceGeometry.teethShapes), feather: 1.5) {
                let amount = value(.teethWhitening)
                let white = colorAdjusted(image) {
                    $0[.exposure] = 0.18 * amount
                    $0[.hsl(.yellow, .saturation)] = -80 * amount
                    $0[.hsl(.orange, .saturation)] = -45 * amount
                }
                image = maskBlend(white, over: image, mask: mask)
            }
            if value(.lipEnhancement) > 0, let mask = regionMask(faces.flatMap(FaceGeometry.lipShapes), feather: 2) {
                let amount = value(.lipEnhancement)
                let rich = colorAdjusted(image) {
                    $0[.saturation] = 35 * amount
                    $0[.contrast] = 12 * amount
                }
                image = maskBlend(rich, over: image, mask: mask)
            }
            if value(.faceDetail) > 0,
               let mask = regionMask(faces.map { .polygon(FaceGeometry.faceOutline($0), subtract: false) }, feather: 8) {
                let crisp = image.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                    kCIInputRadiusKey: 1.6 * scale, kCIInputIntensityKey: 0.7 * value(.faceDetail),
                ]).cropped(to: extent)
                image = maskBlend(crisp, over: image, mask: mask)
            }
            if value(.eyebrowStrays) > 0 {
                // A ring just outside each eyebrow.
                let ring = faces.flatMap { face in
                    FaceGeometry.browShapes(face, expansion: 1.9)
                        + FaceGeometry.browShapes(face, expansion: 1.15).map { shape -> MaskShape in
                            if case .polygon(let points, _) = shape { return .polygon(points, subtract: true) }
                            return shape
                        }
                }
                if let mask = regionMask(ring, feather: 1.5) {
                    let cleaned = removeThinStructures(image, radius: 1.6 * scale)
                    image = maskBlend(cleaned, over: image, mask: scaled(mask, by: CGFloat(value(.eyebrowStrays)), alpha: 1))
                }
            }
        }

        // ---- Hair ----
        let needsPerson = value(.flyawayRemoval) > 0 || overlay == .hairBand || overlay == .clothing
            || (value(.wrinkleReduction) > 0 && retouch[.fabricArea].isEmpty)
        let person = needsPerson ? subjectMasks.mask(.people, for: input, context: context, cacheKey: cacheKey) : nil

        if let person, value(.flyawayRemoval) > 0 || overlay == .hairBand {
            // The band just outside the silhouette, around the head only. The
            // body of the hair is inside the silhouette and is never touched.
            let reach = retouch[.flyawayReach] / 100
            var band = maskBlend(CIImage(color: CIColor.black).cropped(to: extent),
                                 over: dilated(person, radius: (15 + 85 * reach) * scale), mask: person)
            if !faces.isEmpty, let head = regionMask(faces.map { FaceGeometry.headShape($0, reach: reach) }, feather: 20) {
                band = multiplied(band, head)
            }
            band = blur(band, radius: 2 * scale)
            if overlay == .hairBand { overlayMask = band }
            if value(.flyawayRemoval) > 0 {
                let amount = value(.flyawayRemoval)
                let cleaned = removeThinStructures(image, radius: (1.5 + 3 * amount) * scale)
                image = maskBlend(cleaned, over: image, mask: scaled(band, by: CGFloat(min(amount * 1.5, 1)), alpha: 1))
            }
        }
        if let mask = strokeMask(retouch[.hairAssisted], extent: extent, feather: 2 * scale) {
            image = maskBlend(removeThinStructures(image, radius: 3.5 * scale), over: image, mask: mask)
            if overlay == .brush(.hairAssisted) { overlayMask = mask }
        }
        if let mask = strokeMask(retouch[.hairManual], extent: extent, feather: 2 * scale) {
            image = filled(image, mask: mask, scale: scale)
            if overlay == .brush(.hairManual) { overlayMask = mask }
        }

        // ---- Fabric ----
        var clothing: CIImage?
        if let painted = strokeMask(retouch[.fabricArea], extent: extent, feather: 6 * scale) {
            clothing = painted
            if overlay == .brush(.fabricArea) { overlayMask = painted }
        } else if let person {
            // Estimated clothing: the person, below the chin, excluding skin.
            var area = multiplied(person, inverted(skinColorWeight(input)))
            if let lowestChin = faces.map(FaceGeometry.chinY).max() {
                let top = min(lowestChin + 0.01, 1)
                let below: [MaskShape] = [.polygon([.init(x: 0, y: top), .init(x: 1, y: top),
                                                    .init(x: 1, y: 1), .init(x: 0, y: 1)], subtract: false)]
                if let lower = regionMask(below, feather: 10) { area = multiplied(area, lower) }
            }
            clothing = blur(area, radius: 3 * scale)
        }
        if overlay == .clothing { overlayMask = clothing }
        if let clothing, value(.wrinkleReduction) > 0 {
            // Creases are mid-sized shading; weave and stitching are finer and stay.
            let large = (6 + 30 * retouch[.foldSize] / 100) * scale
            let flattened = bandAdjust(image, plus: blur(image, radius: large), minus: blur(image, radius: 2.5 * scale),
                                       amount: value(.wrinkleReduction) * 0.9)
            image = maskBlend(flattened, over: image, mask: clothing)
        }

        // ---- Magic Studio: removal ----
        if value(.dustRemoval) > 0 {
            let cleaned = closeDarkSpots(image, radius: 1.6 * scale)
            image = maskBlend(cleaned, over: image,
                              mask: CIImage(color: CIColor(red: CGFloat(value(.dustRemoval)), green: 0, blue: 0)).cropped(to: extent))
        }
        if let mask = strokeMask(retouch[.objectRemoval], extent: extent, feather: 2.5 * scale) {
            image = filled(image, mask: mask, scale: scale)
            if overlay == .brush(.objectRemoval) { overlayMask = mask }
        }
        return (image, overlayMask)
    }

    // MARK: Background stage

    /// Subject lighting, background blur and background replacement. Runs
    /// after colour adjustments so a replacement colour is exactly as chosen.
    func applyBackground(_ input: CIImage, retouch: RetouchSettings, scale: Double, cacheKey: String?,
                         overlay: RetouchOverlay?) -> (image: CIImage, overlay: CIImage?) {
        let light = retouch[.subjectLight] / 100, blurAmount = retouch[.backgroundBlur] / 100
        let style = retouch.background
        guard light != 0 || blurAmount > 0 || style.kind != .original || overlay == .subject,
              let subject = subjectMasks.mask(.subject, for: input, context: context, cacheKey: cacheKey)
        else { return (input, nil) }
        var image = input
        let extent = image.extent

        if light != 0 {
            let lit = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: light * 1.2])
            image = maskBlend(lit, over: image, mask: subject)
        }
        if blurAmount > 0 {
            // Fill the subject's area first so the subject does not smear into the blur.
            let backdrop = blur(filled(image, mask: subject, scale: scale), radius: (4 + 40 * blurAmount) * scale)
            image = maskBlend(image, over: backdrop, mask: subject)
        }
        switch style.kind {
        case .original:
            break
        case .transparent:
            image = maskBlend(image, over: CIImage(color: CIColor.clear).cropped(to: extent), mask: subject)
        case .color:
            let color = CIColor(red: CGFloat(style.red), green: CGFloat(style.green), blue: CGFloat(style.blue))
            image = maskBlend(image, over: CIImage(color: color).cropped(to: extent), mask: subject)
        case .image:
            if let replacement = CIImage(contentsOf: URL(fileURLWithPath: style.imagePath),
                                         options: [.applyOrientationProperty: true]),
               replacement.extent.width > 0, replacement.extent.height > 0 {
                // Scale to cover the frame, centred.
                let cover = max(extent.width / replacement.extent.width, extent.height / replacement.extent.height)
                var backdrop = normalised(replacement.transformed(by: CGAffineTransform(scaleX: cover, y: cover)))
                backdrop = normalised(backdrop.cropped(to: CGRect(
                    x: (backdrop.extent.width - extent.width) / 2, y: (backdrop.extent.height - extent.height) / 2,
                    width: extent.width, height: extent.height)))
                image = maskBlend(image, over: backdrop, mask: subject)
            }
        }
        return (image, overlay == .subject ? subject : nil)
    }
}
extension RenderEngine {
    /// Heal and clone spots. Each spot copies a circle from its source;
    /// healing keeps the source's texture but takes the tone and colour of
    /// the spot's surroundings.
    func applySpots(_ input: CIImage, spots: [Spot]) -> CIImage {
        var image = input
        let extent = image.extent
        let width = Double(extent.width), height = Double(extent.height), longest = max(width, height)
        for spot in spots {
            let radius = spot.radius * longest
            guard radius >= 1 else { continue }
            // Core Image's origin is bottom-left; spot coordinates are top-left.
            let target = CGPoint(x: spot.x * width, y: (1 - spot.y) * height)
            let source = CGPoint(x: spot.sourceX * width, y: (1 - spot.sourceY) * height)
            let shifted = image.clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: target.x - source.x, y: target.y - source.y))
                .cropped(to: extent)
            var patch = shifted
            if spot.mode == .heal {
                let blurRadius = radius * 0.6
                patch = bandAdjust(shifted, plus: blur(image, radius: blurRadius), minus: blur(shifted, radius: blurRadius), amount: 1)
            }
            let feather = min(max(spot.feather, 0), 1)
            let opacity = CGFloat(min(max(spot.opacity, 0), 1))
            guard let circle = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: target.x, y: target.y),
                "inputRadius0": radius * (1 - feather * 0.8), "inputRadius1": radius,
                "inputColor0": CIColor(red: opacity, green: opacity, blue: opacity), "inputColor1": CIColor.black,
            ])?.outputImage?.cropped(to: extent) else { continue }
            image = maskBlend(patch, over: image, mask: circle)
        }
        return image
    }
}

#endif
