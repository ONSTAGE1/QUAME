#if canImport(CoreImage) && canImport(Vision)
import Foundation
import CoreImage
import CoreGraphics
import ImageIO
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
        ImageArithmetic.addScaled(ImageArithmetic.addScaled(base, plus, by: amount), minus, by: -amount)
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
        maskBlend(fillImage(image, mask: mask, scale: scale), over: image, mask: mask)
    }

    /// Healing fill, as a healing brush does it: the masked area is replaced by
    /// real texture copied from a clean spot beside it (grain, fibres, pattern
    /// all come with it), then shifted in tone and colour so its edges meet the
    /// surroundings. Several nearby source spots are tried; each pixel takes
    /// the one whose texture fits best around the hole.
    ///
    /// - Parameters:
    ///   - target: what to replace (0...1, feathered).
    ///   - forbidden: what must never be copied from or matched against (for
    ///     example the hair body beside a flyaway).
    func healed(_ image: CIImage, target: CIImage, forbidden: CIImage? = nil, scale: Double) -> CIImage {
        let extent = image.extent
        guard let shape = holeShape(target, extent: extent) else { return image }
        if ProcessInfo.processInfo.environment["ROSINA_FLYAWAY_DEBUG"] != nil {
            print(String(format: "[heal-debug] hole %.0f×%.0f half-width %.1f px", shape.bounds.width, shape.bounds.height, shape.halfWidth))
        }
        // Copy from at least one hole width away, so the source is clear of it.
        let base = max(2 * shape.halfWidth, 6 * scale, 4)
        let distances = [1.3 * base, 2.2 * base]
        let margin = (distances.last ?? base) + min(6 * base, 256) + 8
        let work = shape.bounds.insetBy(dx: -margin, dy: -margin).intersection(extent).integral
        guard !work.isEmpty else { return image }
        let source = image.clampedToExtent()
        let solid = thresholded(target, at: 0.02, softness: 0.02).cropped(to: work)
        let blockedHere = (forbidden.map { maximum(solid, thresholded($0, at: 0.5, softness: 0.05).cropped(to: work)) } ?? solid)
        let blockedAll = blockedHere.clampedToExtent()
        let local = image.cropped(to: work)
        let radii = [min(6 * base, 256), min(2 * base, 96), 0.7 * base, 2]
        var best: CIImage?, bestCost: CIImage?
        for distance in distances {
            for step in 0..<8 {
                let angle = Double(step) * .pi / 4
                let dx = (cos(angle) * distance).rounded(), dy = (sin(angle) * distance).rounded()
                let move = CGAffineTransform(translationX: -dx, y: -dy)    // pixel p shows the source at p + d
                let copied = source.transformed(by: move).cropped(to: work)
                let copiedBlocked = blockedAll.transformed(by: move).cropped(to: work)
                let unknown = maximum(blockedHere, copiedBlocked)
                // Tone and colour: the difference along the edge, carried smoothly inside.
                let gap = ImageArithmetic.addScaled(local, copied, by: -1, plus: 0.5).cropped(to: work)
                let correction = fillImage(gap, mask: unknown, scale: 1, radii: radii)
                let candidate = ImageArithmetic.addScaled(copied, correction, by: 1, plus: -0.5).cropped(to: work)
                // Texture fit: what the tone shift cannot explain around the hole.
                let misfit = lumaImage(absoluteDifference(gap, correction)).cropped(to: work)
                let cost = added(fillImage(misfit, mask: unknown, scale: 1, radii: radii),
                                 thresholded(copiedBlocked, at: 0.1, softness: 0.1))   // never copy the hole itself
                if let b = best, let c = bestCost {
                    best = ImageArithmetic.choose(b, cost: c, or: candidate, cost: cost).cropped(to: work)
                    bestCost = minimum(c, cost)
                } else {
                    best = candidate; bestCost = cost
                }
            }
        }
        guard let best else { return image }
        return maskBlend(best, over: image, mask: target.cropped(to: work)).cropped(to: extent)
    }

    /// Where a mask is (bounding box) and how thick it is (half the widest
    /// stroke), from a reduced copy.
    private func holeShape(_ mask: CIImage, extent: CGRect) -> (bounds: CGRect, halfWidth: Double)? {
        let side: CGFloat = 512
        let reduce = min(1, side / max(extent.width, extent.height))
        guard let pixels = reducedPixels(mask, extent: extent, side: side) else { return nil }
        let small = extent.applying(CGAffineTransform(scaleX: reduce, y: reduce)).integral
        let w = Int(small.width), h = Int(small.height)
        guard pixels.count >= w * h * 4 else { return nil }
        guard w > 0, h > 0 else { return nil }
        var minX = w, maxX = -1, minY = h, maxY = -1
        var distance = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let v = pixels[(y * w + x) * 4]
                if v > 0.02 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
                distance[y * w + x] = v > 0.5 ? 1e6 : 0
            }
        }
        guard maxX >= 0 else { return nil }
        // Chamfer distance to the outside (two passes).
        for y in 0..<h {
            for x in 0..<w where distance[y * w + x] > 0 {
                var d = distance[y * w + x]
                d = min(d, x > 0 ? distance[y * w + x - 1] + 1 : 1)
                d = min(d, y > 0 ? distance[(y - 1) * w + x] + 1 : 1)
                distance[y * w + x] = d
            }
        }
        var widest: Float = 0
        for y in stride(from: h - 1, through: 0, by: -1) {
            for x in stride(from: w - 1, through: 0, by: -1) where distance[y * w + x] > 0 {
                var d = distance[y * w + x]
                d = min(d, x < w - 1 ? distance[y * w + x + 1] + 1 : 1)
                d = min(d, y < h - 1 ? distance[(y + 1) * w + x] + 1 : 1)
                distance[y * w + x] = d
                widest = max(widest, d)
            }
        }
        // Rows may run either way up; take both readings of the vertical span.
        let x0 = small.minX / reduce + CGFloat(minX) / reduce, x1 = small.minX / reduce + CGFloat(maxX + 1) / reduce
        let ya = CGFloat(minY) / reduce, yb = CGFloat(maxY + 1) / reduce
        let y0 = extent.minY + min(ya, extent.height - yb), y1 = extent.minY + max(yb, extent.height - ya)
        let pad = 2 / reduce
        return (CGRect(x: x0 - pad, y: y0 - pad, width: x1 - x0 + 2 * pad, height: y1 - y0 + 2 * pad),
                Double(widest) / Double(reduce))
    }

    /// The fill itself: what the masked area is rebuilt with. `radii` run from
    /// coarse to fine; thin holes need only fine ones.
    private func fillImage(_ image: CIImage, mask: CIImage, scale: Double,
                           radii: [Double] = [256, 64, 16, 4]) -> CIImage {
        let extent = image.extent
        let clear = CIImage(color: CIColor.clear).cropped(to: extent)
        let hole = maskBlend(clear, over: image, mask: hardened(mask))    // premultiplied, alpha = 1 − mask
        var stacked: CIImage?
        for radius in radii {
            let level = blur(hole, radius: radius * scale)
            if let below = stacked {
                stacked = level.applyingFilter("CISourceOverCompositing", parameters: [kCIInputBackgroundImageKey: below])
            } else {
                stacked = level
            }
        }
        guard let stacked else { return image }
        // (CIUnpremultiply followed by CIColorMatrix divided by coverage twice,
        // brightening every fill.)
        return ImageArithmetic.opaqueAverage(stacked).cropped(to: extent)
    }

    // MARK: Dust removal

    /// Removes isolated dark specks (sensor dust, lint) from smooth areas and
    /// rebuilds them with the texture beside them. A dark detail counts as a
    /// speck only when it is clearly darker than its surroundings, has few
    /// other dark details near it (lace, braids, weave and text are dense) and
    /// sits on a smooth surface.
    ///
    /// - Parameters:
    ///   - sensitivity: 0...1; higher finds fainter specks.
    ///   - avoid: an area to leave untouched (people), or nil.
    func removeDust(_ image: CIImage, sensitivity: Double, avoid: CIImage? = nil, scale: Double)
        -> (image: CIImage, mask: CIImage) {
        let extent = image.extent
        let sensitivity = min(max(sensitivity, 0), 1)
        let raw = lumaImage(image).applyingFilter("CILinearToSRGBToneCurve").cropped(to: extent)
        let luma = blur(raw, radius: max(scale, 0.8))                  // grain alone must not read as specks
        let radius = max(6 * scale, 2)
        let closed = morphology(morphology(luma, "CIMorphologyMaximum", radius: radius), "CIMorphologyMinimum", radius: radius)
        let depth = difference(closed, luma)                       // how much darker than its surroundings
        let all = CIImage(color: .white).cropped(to: extent)
        // What grain alone gives: the median depth (most of any photograph is not detail).
        var grain: Double = 0.005
        if let p = reducedPixels(depth, extent: extent, side: 1024) {
            var v: [Float] = []
            v.reserveCapacity(p.count / 4)
            for i in stride(from: 0, to: p.count, by: 4) { v.append(p[i]) }
            if !v.isEmpty { v.sort(); grain = Double(v[v.count / 2]) }
        }
        let threshold = max(0.02, (8 - 4 * sensitivity) * grain)
        let spots = thresholded(depth, at: threshold, softness: threshold * 0.3)
        // Isolated: few other dark details nearby (lace, braids, weave and text are dense).
        let detail = thresholded(depth, at: 0.7 * threshold, softness: 0.1 * threshold)
        let sparse = inverted(thresholded(boxBlur(detail, radius: 8 * radius), at: 0.04, softness: 0.02))
        // On a smooth surface.
        let surface = boxBlur(absoluteDifference(closed, blur(closed, radius: 4 * radius)), radius: 4 * radius)
        let smooth = inverted(thresholded(surface, at: max(0.012, 4 * grain), softness: 0.008))
        var mask = multiplied(multiplied(spots, sparse), smooth)
        if ProcessInfo.processInfo.environment["ROSINA_DUST_DEBUG"] != nil {
            print(String(format: "[dust-debug] grain %.4f threshold %.4f spots %.5f ×sparse %.5f ×smooth %.5f (spots×smooth %.5f)",
                         grain, threshold, maskedMean(spots, mask: all), maskedMean(multiplied(spots, sparse), mask: all),
                         maskedMean(mask, mask: all), maskedMean(multiplied(spots, smooth), mask: all)))
        }
        if let avoid { mask = multiplied(mask, inverted(dilated(thresholded(avoid, at: 0.3, softness: 0.1), radius: 4 * radius))) }
        // Cover the speck's soft edge too.
        mask = morphology(thresholded(mask, at: 0.2, softness: 0.2), "CIMorphologyMaximum", radius: max(2.5 * scale, 1.5))
        let soft = scaled(blur(mask, radius: 0.7 * scale), by: 1.6, alpha: 1).applyingFilter("CIColorClamp").cropped(to: extent)
        return (healed(image, target: soft, scale: scale), soft)
    }

    // MARK: Frizz

    /// Tidies the hair outline: fine frizz and wisps standing out from the
    /// hair over a plain backdrop are replaced by the backdrop, copied with its
    /// real texture. The hair's own outline is found by opening the shape of
    /// everything that is not backdrop, so anything thicker than about
    /// `2 × reach` (braids, locs, curls, fingers) is kept as it is.
    ///
    /// - Parameters:
    ///   - region: where to look (around the head).
    ///   - person: the person matte.
    ///   - sensitivity: 0...1; higher removes fainter frizz.
    func removeFrizz(_ image: CIImage, region: CIImage, person: CIImage, sensitivity: Double, scale: Double)
        -> (image: CIImage, mask: CIImage) {
        let extent = image.extent
        let empty = CIImage(color: CIColor.black).cropped(to: extent)
        let sensitivity = min(max(sensitivity, 0), 1)
        let reach = max(6 * scale, 3)
        let display = image.applyingFilter("CILinearToSRGBToneCurve").cropped(to: extent)
        // Backdrop for certain: well away from the matte.
        // Only open backdrop counts: a pocket between people (where curls may hang in
        // front of a shirt the matte missed) is opened away.
        let clear = thresholded(inverted(dilated(thresholded(person, at: 0.35, softness: 0.1), radius: 3 * reach)),
                                at: 0.5, softness: 0.01)
        let all = CIImage(color: .white).cropped(to: extent)
        // The matte can miss a white shirt; so backdrop must also be the backdrop's
        // usual tone, and smooth (no folds, no lace).
        let tone = lumaImage(display).cropped(to: extent)
        let reference = maskedMean(tone, mask: clear)
        let similar = multiplied(thresholded(tone, at: reference - 0.12, softness: 0.03),
                                 inverted(thresholded(tone, at: reference + 0.12, softness: 0.03)))
        // Folds and lace, not grain: compare two blurs, both coarser than the grain.
        let texture = boxBlur(absoluteDifference(blur(tone, radius: max(1.5 * scale, 1)), blur(tone, radius: 2 * reach)),
                              radius: reach)
        let smooth = inverted(thresholded(texture, at: 0.03, softness: 0.01))
        // A local vote, so frizz lying on the backdrop doesn't disqualify it.
        let looksLikeBackdrop = thresholded(boxBlur(multiplied(similar, smooth), radius: 6 * reach), at: 0.6, softness: 0.1)
        let candidate = thresholded(multiplied(clear, looksLikeBackdrop), at: 0.5, softness: 0.01)
        // Seeds of open backdrop, grown back through clear area up to the hair: the vote
        // fails right beside the hair, but backdrop joined to open backdrop is backdrop.
        var certain = thresholded(morphology(candidate, "CIMorphologyMinimum", radius: 5 * reach), at: 0.5, softness: 0.01)
        // Only through backdrop-toned pixels: never across a white shirt the matte missed.
        let path = thresholded(multiplied(clear, similar), at: 0.5, softness: 0.01)
        for _ in 0..<4 {
            certain = multiplied(morphology(certain, "CIMorphologyMaximum", radius: 2 * reach), path)
        }
        certain = multiplied(thresholded(certain, at: 0.5, softness: 0.01), connectedToFrame(path))
        if ProcessInfo.processInfo.environment["ROSINA_FLYAWAY_DEBUG"] != nil {
            print(String(format: "[frizz-debug] scale %.2f reach %.1f person %.3f backdrop tone %.3f clear %.3f similar %.3f smooth %.3f candidate %.3f certain %.3f",
                         scale, reach, maskedMean(person, mask: all), reference, maskedMean(clear, mask: all),
                         maskedMean(multiplied(clear, similar), mask: all), maskedMean(multiplied(clear, smooth), mask: all),
                         maskedMean(candidate, mask: all), maskedMean(certain, mask: all)))
        }
        guard maskedMean(multiplied(certain, region), mask: all) > 1e-4 else { return (image, empty) }
        // The backdrop continued smoothly under the hair.
        let plate = fillImage(display, mask: inverted(certain), scale: scale, radii: [200, 60, 20, 6])
        let luma = lumaImage(display).cropped(to: extent)
        let noise = maskedMean(absoluteDifference(luma, blur(luma, radius: max(1.5 * scale, 1))), mask: certain) * 1.25
        let threshold = max(0.025, (6 - 3 * sensitivity) * noise)
        let away = lumaImage(absoluteDifference(display, plate)).cropped(to: extent)
        let foreground = thresholded(away, at: threshold, softness: 0.5 * threshold)
        // The hair body: everything not backdrop, with thin protrusions opened away.
        // A see-through mat of frizz (backdrop showing between the hairs) is not solid hair.
        let dense = thresholded(boxBlur(foreground, radius: max(2 * scale, 1)), at: 0.75, softness: 0.1)
        let shape = thresholded(maximum(dense, thresholded(person, at: 0.9, softness: 0.05)), at: 0.5, softness: 0.01)
        let body = morphology(morphology(shape, "CIMorphologyMinimum", radius: reach), "CIMorphologyMaximum", radius: reach)
        let opened = thresholded(body, at: 0.5, softness: 0.05)
        // Frizz: not backdrop, outside the body, beside clear backdrop, in the search area.
        let nearBackdrop = thresholded(boxBlur(certain, radius: 4 * reach), at: 0.12, softness: 0.08)
        // Never inside the matte: where Vision is sure it is a person, nothing is frizz.
        let outside = inverted(thresholded(person, at: 0.5, softness: 0.1))
        // A mat of short frizz along the hairline is dense enough to pass for the body.
        // It is a thin band just beyond where the matte puts the head's edge. A braid or
        // lock also starts in that band, but carries on far beyond it: those are kept,
        // with their roots.
        let confident = thresholded(person, at: 0.5, softness: 0.1)
        let band = thresholded(dilated(confident, radius: 5 * reach), at: 0.5, softness: 0.1)
        let far = multiplied(opened, inverted(thresholded(dilated(confident, radius: 6 * reach), at: 0.5, softness: 0.1)))
        let long = multiplied(far, thresholded(boxBlur(far, radius: 3 * reach), at: 0.15, softness: 0.05))
        let kept = thresholded(morphology(long, "CIMorphologyMaximum", radius: 7 * reach), at: 0.5, softness: 0.05)
        // The mat itself and its fringe hide the backdrop close by: look a little further.
        let backdropBeyond = thresholded(boxBlur(certain, radius: 10 * reach), at: 0.04, softness: 0.02)
        let mat = multiplied(multiplied(multiplied(multiplied(multiplied(opened, band), outside), inverted(kept)),
                                        backdropBeyond), region)
        let solid = thresholded(multiplied(opened, inverted(thresholded(mat, at: 0.5, softness: 0.2))), at: 0.5, softness: 0.05)
        // Frizz is seen against the backdrop: some backdrop shows around it.
        // Curls lying over a white shirt are surrounded by shirt, and are kept.
        let openAround = thresholded(boxBlur(inverted(foreground), radius: 2 * reach), at: 0.1, softness: 0.05)
        var frizz = multiplied(multiplied(multiplied(multiplied(multiplied(foreground, inverted(solid)), region),
                                                     nearBackdrop), outside), openAround)
        frizz = maximum(frizz, mat)
        if ProcessInfo.processInfo.environment["ROSINA_FLYAWAY_DEBUG"] != nil {
            let inBand = multiplied(multiplied(opened, band), region)
            print(String(format: "[frizz-debug] mat: band %.5f ×outside %.5f ×not-long %.5f ×near %.5f mat %.5f",
                         maskedMean(inBand, mask: all), maskedMean(multiplied(inBand, outside), mask: all),
                         maskedMean(multiplied(inBand, inverted(kept)), mask: all),
                         maskedMean(multiplied(inBand, backdropBeyond), mask: all), maskedMean(mat, mask: all)))
            if let dir = ProcessInfo.processInfo.environment["ROSINA_FRIZZ_DUMP"] {
                for (name, img) in [("foreground", foreground), ("opened", opened), ("kept", kept), ("mat", mat), ("solid", solid)] {
                    if let cg = context.createCGImage(img, from: extent) {
                        let url = URL(fileURLWithPath: dir).appendingPathComponent("frizz-\(name).png")
                        if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                            CGImageDestinationAddImage(dest, cg, nil); CGImageDestinationFinalize(dest)
                        }
                    }
                }
            }
            let base = multiplied(multiplied(foreground, inverted(solid)), region)
            print(String(format: "[frizz-debug] seeds: base %.5f ×near %.5f ×outside %.5f ×open %.5f",
                         maskedMean(base, mask: all), maskedMean(multiplied(base, nearBackdrop), mask: all),
                         maskedMean(multiplied(base, outside), mask: all), maskedMean(multiplied(base, openAround), mask: all)))
            print(String(format: "[frizz-debug] noise %.4f threshold %.4f foreground %.5f outside body %.5f frizz %.5f",
                         noise, threshold, maskedMean(multiplied(foreground, region), mask: all),
                         maskedMean(multiplied(multiplied(foreground, inverted(solid)), region), mask: all),
                         maskedMean(frizz, mask: all)))
        }
        guard maskedMean(frizz, mask: all) > 1e-6 else { return (image, empty) }
        // Faint tips too: grow into any weaker difference from the backdrop next to found frizz.
        let faint = multiplied(multiplied(thresholded(away, at: 0.4 * threshold, softness: 0.2 * threshold), inverted(solid)), outside)
        frizz = thresholded(frizz, at: 0.3, softness: 0.2)
        for _ in 0..<3 {
            frizz = maximum(frizz, multiplied(morphology(frizz, "CIMorphologyMaximum", radius: max(2 * scale, 1)), faint))
        }
        frizz = morphology(frizz, "CIMorphologyMaximum", radius: max(1.5 * scale, 1))
        let soft = scaled(blur(frizz, radius: 0.7 * scale), by: 1.6, alpha: 1).applyingFilter("CIColorClamp").cropped(to: extent)
        return (healed(image, target: multiplied(soft, inverted(solid)), forbidden: solid, scale: scale), soft)
    }

    /// The part of a mask joined to the frame's edge through the mask (worked out
    /// at reduced size): open backdrop, not a pocket enclosed by people.
    private func connectedToFrame(_ mask: CIImage) -> CIImage {
        let extent = mask.extent
        let reduce = min(1, 384 / max(extent.width, extent.height))
        let small = thresholded(mask.transformed(by: CGAffineTransform(scaleX: reduce, y: reduce)), at: 0.7, softness: 0.05)
        let box = small.extent
        let inner = CIImage(color: .white).cropped(to: box.insetBy(dx: 2, dy: 2))
            .composited(over: CIImage(color: .black).cropped(to: box)).cropped(to: box)
        var reached = multiplied(inverted(inner), small)
        for _ in 0..<80 {
            reached = multiplied(morphology(reached, "CIMorphologyMaximum", radius: 3), small)
        }
        let back = reached.transformed(by: CGAffineTransform(scaleX: 1 / reduce, y: 1 / reduce)).cropped(to: extent)
        return thresholded(morphology(back, "CIMorphologyMaximum", radius: 2 / reduce), at: 0.3, softness: 0.1)
    }

    // MARK: Strand removal

    /// The mean of a grey image's red channel over a mask (weights 0...1).
    private func maskedMean(_ grey: CIImage, mask: CIImage) -> Double {
        let extent = mask.extent
        func average(_ image: CIImage) -> Float {
            let out = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: extent)])
            var pixel = [Float](repeating: 0, count: 4)
            context.render(out, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(origin: out.extent.origin,
                           size: CGSize(width: 1, height: 1)), format: .RGBAf, colorSpace: nil)
            return pixel[0]
        }
        let coverage = average(mask)
        guard coverage > 1e-4 else { return 0 }
        return Double(average(multiplied(grey, mask)) / coverage)
    }

    /// A grey image whose value is the luminance.
    private func lumaImage(_ image: CIImage) -> CIImage {
        let weights = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": weights, "inputGVector": weights, "inputBVector": weights,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
    }

    /// `a − b`, per channel.
    private func difference(_ a: CIImage, _ b: CIImage) -> CIImage {
        ImageArithmetic.addScaled(a, b, by: -1).cropped(to: a.extent)
    }

    /// `|a − b|`, per channel.
    private func absoluteDifference(_ a: CIImage, _ b: CIImage) -> CIImage {
        ImageArithmetic.absoluteDifference(a, b).cropped(to: a.extent)
    }

    private func added(_ a: CIImage, _ b: CIImage) -> CIImage {
        ImageArithmetic.addScaled(a, b, by: 1).cropped(to: a.extent)
    }

    private func maximum(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: b]).cropped(to: a.extent)
    }

    private func minimum(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: b]).cropped(to: a.extent)
    }
    /// Weighted (normalised) blur, as `averaged` inside straightenFabric.
    private func normalisedBlur(_ x: CIImage, over weight: CIImage, radius: Double) -> CIImage {
        ImageArithmetic.ratio(blur(multiplied(x, weight), radius: radius), blur(weight, radius: radius)).cropped(to: x.extent)
    }
    /// RGBA floats of `image` reduced to at most `side` pixels on the longer side (as fabricColours reads).
    private func reducedPixels(_ image: CIImage, extent: CGRect, side: CGFloat = 384) -> [Float]? {
        let reduce = min(1, side / max(extent.width, extent.height))
        let small = image.cropped(to: extent).transformed(by: CGAffineTransform(scaleX: reduce, y: reduce))
        let bounds = small.extent.integral
        guard !bounds.isInfinite, !bounds.isNull, bounds.width >= 1, bounds.height >= 1 else { return nil }
        let width = Int(bounds.width), height = Int(bounds.height)
        var pixels = [Float](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            context.render(small, toBitmap: buffer.baseAddress!, rowBytes: width * 16, bounds: bounds, format: .RGBAf, colorSpace: nil)
        }
        return pixels
    }

    /// 0 below `threshold`, rising to 1 over `softness` above it.
    private func thresholded(_ grey: CIImage, at threshold: Double, softness: Double) -> CIImage {
        let gain = CGFloat(1 / max(softness, 1e-4))
        let bias = CGFloat(-threshold) * gain
        return grey.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: gain, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: gain, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 1),
        ]).applyingFilter("CIColorClamp").cropped(to: grey.extent)   // a bias makes the extent infinite
    }

    private func boxBlur(_ image: CIImage, radius: Double) -> CIImage {
        image.clampedToExtent().applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: max(radius, 1)])
            .cropped(to: image.extent)
    }

    /// Measures, on the backdrop where `weight` is set: the grain (σ of the
    /// luminance noise) and the typical texture left once thin lines are
    /// removed. Medians of a downscaled copy, so hair or strands caught in the
    /// sample do not move them.
    /// Measures, on the backdrop where `weight` is set: the grain (σ of the
    /// luminance noise), how strongly ordinary grain shows up as "thin line"
    /// (90th percentile of `residual`), and the typical texture left once thin
    /// lines are removed. Percentiles of a downscaled copy, so hair or strands
    /// caught in the sample barely move them.
    private func backdropStatistics(highPass: CIImage, residual: CIImage, texture: CIImage, weight: CIImage)
        -> (sigma: Double, grainLine: Double, texture: Double)? {
        let extent = highPass.extent
        let reduce = min(1, 768 / max(extent.width, extent.height))
        func read(_ a: CIImage, _ b: CIImage) -> [Float]? {
            let small = ImageArithmetic.pack(a.cropped(to: extent), b.cropped(to: extent), weight.cropped(to: extent))
                .transformed(by: CGAffineTransform(scaleX: reduce, y: reduce))
            let bounds = small.extent.integral
            guard !bounds.isInfinite, !bounds.isNull, bounds.width >= 1, bounds.height >= 1 else { return nil }
            let width = Int(bounds.width), height = Int(bounds.height)
            var pixels = [Float](repeating: 0, count: width * height * 4)
            pixels.withUnsafeMutableBytes { buffer in
                context.render(small, toBitmap: buffer.baseAddress!, rowBytes: width * 16, bounds: bounds,
                               format: .RGBAf, colorSpace: nil)
            }
            return pixels
        }
        guard let first = read(highPass, texture), let second = read(residual, residual) else { return nil }
        var noise: [Float] = [], textures: [Float] = [], lines: [Float] = []
        for i in stride(from: 0, to: first.count, by: 4) where first[i + 2] > 0.5 {
            noise.append(first[i]); textures.append(first[i + 1]); lines.append(second[i])
        }
        guard noise.count >= 64 else { return nil }
        noise.sort(); textures.sort(); lines.sort()
        // Mean absolute deviation × 1.25 ≈ σ for Gaussian grain.
        return (Double(noise[noise.count / 2]) * 1.25, Double(lines[lines.count * 9 / 10]),
                Double(textures[textures.count / 2]))
    }

    /// The garment's colours, most common first (up to six). Those covering
    /// at least 4% are fabrics (`fabricCount`); the rest are prints. Measured
    /// over the garment (`mask` above 0.5), as features from
    /// `ImageArithmetic.fabricFeature`. Found by k-means on a reduced render;
    /// colours that differ only as much as folds and light make are merged.
    /// Empty when the garment is too small to measure. Also returns the share
    /// of the garment that is edges (`edges` above 0.5), which tells a fine
    /// pattern from plain or broadly patterned cloth.
    private func fabricColours(_ image: CIImage, luma: CIImage, mask: CIImage, edges: CIImage, fabricShare: Float = 0.04)
        -> (centres: [SIMD3<Float>], fabricCount: Int, edgeShare: Double, sheenOf: [Int: Int]) {
        let extent = image.extent
        let reduce = min(1, 384 / max(extent.width, extent.height))
        func read(_ i: CIImage) -> [Float]? {
            let small = i.cropped(to: extent).transformed(by: CGAffineTransform(scaleX: reduce, y: reduce))
            let bounds = small.extent.integral
            guard !bounds.isInfinite, !bounds.isNull, bounds.width >= 1, bounds.height >= 1 else { return nil }
            let width = Int(bounds.width), height = Int(bounds.height)
            var pixels = [Float](repeating: 0, count: width * height * 4)
            pixels.withUnsafeMutableBytes { buffer in
                context.render(small, toBitmap: buffer.baseAddress!, rowBytes: width * 16, bounds: bounds,
                               format: .RGBAf, colorSpace: nil)
            }
            return pixels
        }
        guard let colour = read(ImageArithmetic.opaqueAverage(image)),
              let other = read(ImageArithmetic.pack(luma, mask, edges)), colour.count == other.count else { return ([], 0, 0, [:]) }
        var points: [SIMD3<Float>] = []
        var garment = 0, edged = 0
        for i in stride(from: 0, to: other.count, by: 4) where other[i + 1] > 0.5 {
            garment += 1
            if other[i + 2] >= 0.5 { edged += 1; continue }
            points.append(ImageArithmetic.fabricFeature(SIMD3(colour[i], colour[i + 1], colour[i + 2]), luma: other[i]))
        }
        let share = Double(edged) / Double(max(garment, 1))
        guard points.count >= 64 else { return ([], 0, share, [:]) }
        let clusters = Self.clusterFabrics(points)
        let centres = clusters.prefix(6).map(\.centre)
        let fabrics = clusters.prefix(6).filter { $0.share >= fabricShare }.count
        var sheenOf: [Int: Int] = [:]
        for j in fabrics..<centres.count {
            if let i = (0..<fabrics).first(where: { Self.isSheen(centres[j], of: centres[$0], textured: fabricShare > 0.04) }) {
                sheenOf[j] = i
            }
        }
        return (centres, fabrics, share, sheenOf)
    }

    /// Velvet and other pile turn a little paler where a fold turns it to the
    /// light, and dark dyes turn greyer in deep shadow: the same cloth, moved
    /// straight toward grey (by at most a third of the way) at about the same
    /// brightness. A minor colour like that is part of the fabric, not a print.
    /// In a textured cloth (`textured`: fur, whose tips are paler than its
    /// roots) the shades of one fibre reach further: up to 70% of the way to
    /// grey or as far away from it, at up to about 5× the brightness.
    static func isSheen(_ colour: SIMD3<Float>, of fabric: SIMD3<Float>, textured: Bool = false) -> Bool {
        guard abs(colour.z - fabric.z) < (textured ? 0.35 : 0.15) else { return false }
        let towardGrey = SIMD2(1 - fabric.x, 1 - fabric.y)
        let reach = (towardGrey * towardGrey).sum().squareRoot()
        guard reach > 0.3 else { return false }
        let unit = towardGrey / reach
        let d = SIMD2(colour.x - fabric.x, colour.y - fabric.y)
        let along = (d * unit).sum(), across = abs(d.x * unit.y - d.y * unit.x)
        // Textured cloth also deepens in colour toward the roots (along < 0).
        let lowest: Float = textured ? -0.7 * reach : 0
        return along > lowest && along < reach * (textured ? 0.7 : 1.0 / 3) && across < 0.06 + 0.15 * abs(along)
    }

    /// k-means (k = 8, farthest-point start), then merging of near centres and
    /// dropping of small ones. Separate so it can be tested directly.
    static func clusterFabrics(_ points: [SIMD3<Float>]) -> [(centre: SIMD3<Float>, share: Float)] {
        func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { ((a - b) * (a - b)).sum().squareRoot() }
        let mean = points.reduce(SIMD3<Float>(repeating: 0), +) / Float(points.count)
        var centres = [points.min { distance($0, mean) < distance($1, mean) }!]
        // More centres than fabrics, so prints get centres of their own
        // instead of pulling two fabrics into one.
        while centres.count < 8 {
            centres.append(points.max { a, b in
                centres.map { distance(a, $0) }.min()! < centres.map { distance(b, $0) }.min()!
            }!)
        }
        var counts = [Int](repeating: 0, count: centres.count)
        for _ in 0..<12 {
            var sums = [SIMD3<Float>](repeating: SIMD3(repeating: 0), count: centres.count)
            counts = [Int](repeating: 0, count: centres.count)
            for p in points {
                let k = centres.indices.min { distance(p, centres[$0]) < distance(p, centres[$1]) }!
                sums[k] += p; counts[k] += 1
            }
            for k in centres.indices where counts[k] > 0 { centres[k] = sums[k] / Float(counts[k]) }
        }
        // Merge centres that differ only as folds and light make a single
        // fabric differ: similar colour, and brightness within about 8×.
        var merged: [(centre: SIMD3<Float>, count: Int)] = []
        for (centre, count) in zip(centres, counts) where count > 0 {
            if let j = merged.firstIndex(where: { other in
                let dc = SIMD2(centre.x - other.centre.x, centre.y - other.centre.y)
                return (dc * dc).sum().squareRoot() < 0.15 && abs(centre.z - other.centre.z) < 0.45
            }) {
                let total = merged[j].count + count
                merged[j].centre = (merged[j].centre * Float(merged[j].count) + centre * Float(count)) / Float(total)
                merged[j].count = total
            } else {
                merged.append((centre, count))
            }
        }
        return merged.sorted { $0.count > $1.count }
            .map { ($0.centre, Float($0.count) / Float(points.count)) }
    }

    /// Finds thin strands (lines at most about 2 × `radius` pixels wide that are
    /// darker or lighter than what is around them) inside `region`, and rebuilds
    /// what is behind them from the backdrop. It does not blur: pixels that are
    /// not strands are left exactly as they were.
    ///
    /// A pixel is removed only when every test agrees:
    /// 1. it is part of a thin line clearly stronger than the photograph's own
    ///    grain (measured on the backdrop of this photograph);
    /// 2. what is around it, with thin lines taken out, is smooth backdrop:
    ///    braids, locs and curls stay textured, an out-of-focus backdrop does not;
    /// 3. it continues along a line, so specks of grain or texture are ignored;
    /// 4. when `background` is given, it is surrounded mostly by background;
    /// 5. when `person` (a detailed matte) is given, it is outside the solid
    ///    part of the person: the body of the hair is never touched. Where the
    ///    matte sees partial coverage (single loose hairs) fainter lines count.
    ///
    /// - Parameters:
    ///   - sensitivity: 0...1; higher finds fainter strands.
    /// - Returns: the retouched image and the mask of what was removed.
    func removeStrands(_ image: CIImage, region: CIImage, background: CIImage?, person: CIImage? = nil,
                       sensitivity: Double, scale: Double) -> (image: CIImage, mask: CIImage) {
        let extent = image.extent
        let empty = CIImage(color: CIColor.black).cropped(to: extent)
        let sensitivity = min(max(sensitivity, 0), 1)
        // Measured on display-encoded brightness: the renderer works in linear
        // light, where dark strands would barely differ from a dark backdrop.
        let luma = lumaImage(image).applyingFilter("CILinearToSRGBToneCurve").cropped(to: extent)
        let radius = max(2 * scale, 1)
        func closing(_ i: CIImage, _ r: Double) -> CIImage {
            morphology(morphology(i, "CIMorphologyMaximum", radius: r), "CIMorphologyMinimum", radius: r)
        }
        func opening(_ i: CIImage, _ r: Double) -> CIImage {
            morphology(morphology(i, "CIMorphologyMinimum", radius: r), "CIMorphologyMaximum", radius: r)
        }
        let residual = maximum(difference(closing(luma, radius), luma), difference(luma, opening(luma, radius)))

        // Backdrop, with the hair body and its edge excluded.
        let backdrop = background.map { hardened(thresholded($0, at: 0.5, softness: 0.05)) }
        let around = background.map { thresholded(boxBlur($0, radius: max(5 * scale, 2)), at: 0.55, softness: 0.08) }
        let weight = backdrop.map { multiplied(region, $0) } ?? region

        // Texture once lines are taken out (test 2).
        let cleaned = opening(closing(luma, radius + 1), radius + 1)
        let texture = boxBlur(absoluteDifference(cleaned, blur(cleaned, radius: 3 * scale)), radius: 4 * scale)
        let highPass = absoluteDifference(luma, blur(luma, radius: 1.5 * scale))
        guard let stats = backdropStatistics(highPass: highPass, residual: residual, texture: texture,
                                             weight: thresholded(weight, at: 0.5, softness: 0.01))
        else {
            if ProcessInfo.processInfo.environment["ROSINA_FLYAWAY_DEBUG"] != nil { print("[flyaway-debug] no backdrop statistics") }
            return (image, empty)
        }

        // Test 1: well above both the grain and what grain alone produces as
        // "lines" on this photograph's backdrop. Fainter lines are accepted
        // where the matte sees loose hair.
        let threshold = max(0.008, (4.5 - 3 * sensitivity) * stats.sigma, (2.4 - 0.8 * sensitivity) * stats.grainLine)
        var strength = residual
        if let person {
            let partial = multiplied(thresholded(person, at: 0.04, softness: 0.02),
                                     inverted(thresholded(person, at: 0.6, softness: 0.05)))
            strength = added(residual, multiplied(residual, partial))
        }
        let smooth = inverted(thresholded(texture, at: 5 * max(stats.texture, 1e-4), softness: max(stats.texture, 1e-4)))
        let core = person.map {
            inverted(morphology(thresholded($0, at: 0.6, softness: 0.05), "CIMorphologyMaximum", radius: max(2 * scale, 1)))
        }
        var candidates = multiplied(multiplied(thresholded(strength, at: threshold, softness: threshold * 0.15), region), smooth)
        if let around { candidates = multiplied(candidates, around) }
        if let core { candidates = multiplied(candidates, core) }
        // Weaker evidence, accepted only where it continues a strand already
        // found: tapering tips and the root running into the hair.
        var weak = multiplied(multiplied(thresholded(strength, at: 0.5 * threshold, softness: threshold * 0.1), region), smooth)
        if let background { weak = multiplied(weak, thresholded(boxBlur(background, radius: max(3 * scale, 2)), at: 0.3, softness: 0.08)) }
        if let core { weak = multiplied(weak, core) }

        // Test 3: keep pixels that continue along a line in some direction.
        let length = max(5 * scale, 3)
        var support: CIImage?
        for step in 0..<8 {
            let along = candidates.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [
                kCIInputRadiusKey: length, kCIInputAngleKey: Double(step) * .pi / 8,
            ]).cropped(to: extent)
            support = support.map { maximum($0, along) } ?? along
        }
        var mask = multiplied(candidates, thresholded(support ?? empty, at: 0.55, softness: 0.1))
        if ProcessInfo.processInfo.environment["ROSINA_FLYAWAY_DEBUG"] != nil {
            let strong = thresholded(strength, at: threshold, softness: threshold * 0.15)
            let all = CIImage(color: .white).cropped(to: extent)
            let base = multiplied(multiplied(strong, region), smooth)
            print(String(format: "[flyaway-debug] steps: strong∩region∩smooth %.5f, ×around %.5f, ×core %.5f",
                         maskedMean(base, mask: all),
                         around.map { maskedMean(multiplied(base, $0), mask: all) } ?? -1,
                         core.map { maskedMean(multiplied(base, $0), mask: all) } ?? -1))
            print(String(format: "[flyaway-debug] sigma %.4f grainLine %.4f texture %.5f threshold %.4f | region %.4f weight %.4f strong∩region %.5f smooth %.4f candidates %.5f lines %.5f",
                         stats.sigma, stats.grainLine, stats.texture, threshold,
                         maskedMean(region, mask: CIImage(color: .white).cropped(to: extent)),
                         maskedMean(weight, mask: CIImage(color: .white).cropped(to: extent)),
                         maskedMean(multiplied(strong, region), mask: CIImage(color: .white).cropped(to: extent)),
                         maskedMean(smooth, mask: region),
                         maskedMean(candidates, mask: CIImage(color: .white).cropped(to: extent)),
                         maskedMean(mask, mask: CIImage(color: .white).cropped(to: extent))))
        }
        for _ in 0..<3 {
            mask = maximum(mask, multiplied(morphology(mask, "CIMorphologyMaximum", radius: max(2 * scale, 1)), weak))
        }

        // Cover the strand's soft edge, then feather by a fraction of a pixel.
        mask = morphology(mask, "CIMorphologyMaximum", radius: max(scale, 1))
        let soft = scaled(blur(mask, radius: 0.7 * scale), by: 1.6, alpha: 1).applyingFilter("CIColorClamp")

        // Rebuild from the backdrop only (never from the hair beside it), by
        // copying real backdrop texture from beside each strand: grain and
        // detail continue through, so nothing looks smudged or blurred.
        let forbidden = backdrop.map { inverted($0) }
        return (healed(image, target: soft, forbidden: forbidden, scale: scale), soft)
    }

    // MARK: Gloss (leather, satin, PVC)

    private struct GlossEvidence {
        var candidate = 0.0, seed = 0.0, line = 0.0, texture = 0.0
        var inner, luma, denoisedLuma, opened, envelope, excess, exclusion, background, hardDilated, seeds: CIImage?
    }

    /// Crease highlights: narrow, soft, neutral (white-light), elongated ridges above a lower envelope.
    private func glossEvidence(_ image: CIImage, mask: CIImage, scale: Double, stopEarly: Bool) -> GlossEvidence {
        var f = GlossEvidence()
        guard ImageArithmetic.glossKernelsAvailable else { print("[fabric-debug] gloss kernels unavailable"); return f }
        let extent = image.extent
        let inner = thresholded(mask, at: 0.5, softness: 0.01)                                  // M
        let luma = lumaImage(image).cropped(to: extent)
        let denoisedLuma = normalisedBlur(luma, over: inner, radius: max(scale, 0.7))          // L_d
        // Opening at r14: removes bright structures narrower than ~29 px; keeps sheen, valleys, colour steps.
        // A bright wall outside the garment stops corners and thin parts from reading as valleys.
        let reach = max(14 * scale, 3)
        let walled = ImageArithmetic.addScaled(multiplied(denoisedLuma, inner), inverted(inner), by: 4).cropped(to: extent)
        let opened = morphology(morphology(walled, "CIMorphologyMinimum", radius: reach), "CIMorphologyMaximum", radius: reach)
        let envelope = normalisedBlur(opened, over: inner, radius: reach / 2)                  // B_o
        let excess = ImageArithmetic.glossExcess(denoisedLuma, over: envelope).cropped(to: extent)   // X
        f.candidate = maskedMean(thresholded(excess, at: 0.5, softness: 0.15), mask: inner)    // upper bound of the seed share
        if stopEarly && f.candidate <= 0.005 { return f }
        let exclusion = morphology(thresholded(excess, at: 0.2, softness: 0.2), "CIMorphologyMaximum", radius: max(3 * scale, 1))
        let clear = multiplied(mask, inverted(exclusion))                                       // w_B
        let denoised = blur(image, radius: max(scale, 0.7))
        let background = normalisedBlur(denoised, over: clear, radius: max(10 * scale, 3))     // C_B
        // Hardness: a print puts its whole edge into one pixel step; a soft ridge (sigma >= 2.4) at most ~0.4 of its peak.
        let step = ImageArithmetic.neighbourStep(luma).cropped(to: extent)
        if let p = reducedPixels(ImageArithmetic.pack(step, clear, inner), extent: extent) {
            var steps: [Float] = []
            for i in stride(from: 0, to: p.count, by: 4) where p[i + 1] > 0.5 && p[i + 2] > 0.5 { steps.append(p[i]) }
            if steps.count >= 64 { steps.sort(); f.texture = Double(steps[steps.count / 2]) }
        }
        let peak = morphology(ImageArithmetic.glossPeak(luma, minus: envelope, within: inner).cropped(to: extent),
                              "CIMorphologyMaximum", radius: max(3 * scale, 1))
        let solid = thresholded(morphology(mask, "CIMorphologyMinimum", radius: max(3 * scale, 1)), at: 0.97, softness: 0.02)
        let hard = ImageArithmetic.glossHardness(step: step, peak: peak, envelope: envelope, inner: solid, texture: f.texture).cropped(to: extent)
        let hardDilated = dilated(hard, radius: max(16 * scale, 4))
        let seeds = ImageArithmetic.glossSeeds(denoised: denoised, background: background, envelope: envelope, excess: excess,
                                               hardDilated: hardDilated,
                                               inner: multiplied(thresholded(mask, at: 0.9, softness: 0.09), inner)).cropped(to: extent)
        f.seed = maskedMean(seeds, mask: inner)
        f.inner = inner; f.luma = luma; f.denoisedLuma = denoisedLuma; f.opened = opened
        f.envelope = envelope; f.excess = excess; f.exclusion = exclusion; f.background = background
        f.hardDilated = hardDilated; f.seeds = seeds
        if stopEarly && f.seed <= 0.005 { return f }
        // Elongation (as in removeStrands): crease highlights run along the fold.
        let line = thresholded(seeds, at: 0.5, softness: 0.01)
        var support: CIImage?
        for k in 0..<8 {
            let along = line.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [
                kCIInputRadiusKey: max(24 * scale, 6), kCIInputAngleKey: Double(k) * .pi / 8]).cropped(to: extent)
            support = support.map { maximum($0, along) } ?? along
        }
        f.line = maskedMean(multiplied(seeds, thresholded(support ?? line, at: 0.7, softness: 0.15)), mask: inner)
        return f
    }

    /// For tests and diagnostics: the shares behind the gloss gate.
    func glossShares(_ image: CIImage, mask: CIImage, scale: Double) -> (candidate: Double, seed: Double, line: Double) {
        let f = glossEvidence(image, mask: mask, scale: scale, stopEarly: false)
        return (f.candidate, f.seed, f.line)
    }

    /// Splits crease highlights off shiny cloth. nil (nothing to do) unless the gate finds them.
    private func creaseSpecular(_ image: CIImage, mask: CIImage, amount: Double, foldSize: Double, scale: Double,
                                debug: ((String, CIImage) -> Void)?) -> (matte: CIImage, sheen: CIImage, sheenWeight: CIImage)? {
        let amount = min(max(amount, 0), 1)
        guard amount > 0 else { return nil }
        let f = glossEvidence(image, mask: mask, scale: scale, stopEarly: true)
        if debug != nil {
            print(String(format: "[fabric-debug] gloss candidate %.4f seed %.4f line %.4f texture %.5f",
                         f.candidate, f.seed, f.line, f.texture))
        }
        guard f.line > 0.005, let inner = f.inner, let luma = f.luma, let denoisedLuma = f.denoisedLuma,
              let envelope = f.envelope, let excess = f.excess, let exclusion = f.exclusion, let background = f.background,
              let hardDilated = f.hardDilated, let seeds = f.seeds else { return nil }
        let extent = image.extent
        // R1 support: grow seeds along weaker excess (not into prints).
        let weak = multiplied(multiplied(thresholded(excess, at: 0.05, softness: 0.1), inverted(hardDilated)), mask)
        var grown = seeds
        for _ in 0..<3 {
            grown = maximum(grown, multiplied(morphology(grown, "CIMorphologyMaximum", radius: max(2 * scale, 1)), weak))
        }
        let support = multiplied(blur(morphology(grown, "CIMorphologyMaximum", radius: max(4 * scale, 1)), radius: max(2 * scale, 1))
                                    .applyingFilter("CIColorClamp"), mask)                                         // Ta
        // R2 removal envelope: min(opening, exclusion average), so a wide or clipped ridge is filled from both sides.
        let clear = multiplied(mask, inverted(exclusion))
        let near = normalisedBlur(denoisedLuma, over: clear, radius: max(10 * scale, 3))
        let far = normalisedBlur(denoisedLuma, over: clear, radius: max(30 * scale, 8))
        let cover = thresholded(blur(clear, radius: max(10 * scale, 3)), at: 0.1, softness: 0.2)
        let baseline = minimum(envelope, maskBlend(near, over: far, mask: cover))                                  // B
        // R3/R4 dye: the least-white 5% of local background colours.
        let chromaLocal = ImageArithmetic.glossChroma(background).cropped(to: extent)
        let dyeWeight = multiplied(multiplied(clear, inverted(hardDilated)), chromaLocal)
        var dye: SIMD3<Double>?
        if let colours = reducedPixels(background, extent: extent),
           let weights = reducedPixels(ImageArithmetic.pack(dyeWeight, inner, inner), extent: extent), colours.count == weights.count {
            var samples: [(white: Double, chroma: SIMD3<Double>)] = []
            for i in stride(from: 0, to: colours.count, by: 4) where weights[i] > 0.5 && weights[i + 1] > 0.5 {
                let c = SIMD3(Double(colours[i]), Double(colours[i + 1]), Double(colours[i + 2]))
                let s = c.sum()
                if s > 1e-5 { samples.append((c.min() / s, c / s)) }
            }
            if samples.count >= 64 {
                samples.sort { $0.white < $1.white }
                let chosen = samples.prefix(max(samples.count / 20, 1))
                var k = chosen.reduce(SIMD3<Double>(repeating: 0)) { $0 + $1.chroma } / Double(chosen.count)
                k /= k.sum()
                if 3 * (k * k).sum() - 1 >= 0.06 { dye = k }
            }
        }
        let zero = CIImage(color: CIColor.black).cropped(to: extent)
        var split = zero, trust = zero, chroma = zero
        if let dye {   // R5/R6 chromatic split and trust
            split = ImageArithmetic.glossSplit(image, denoised: blur(image, radius: max(scale, 0.7)), support: support, dye: dye).cropped(to: extent)
            let diffuseScale = normalisedBlur(split, over: clear, radius: max(10 * scale, 3))
            trust = ImageArithmetic.glossTrust(split: split, diffuseScale: diffuseScale, mask: mask, hardDilated: hardDilated).cropped(to: extent)
            chroma = chromaLocal
        }
        // R7 matte
        let matte = ImageArithmetic.glossRemove(image, luma: luma, denoisedLuma: denoisedLuma, envelope: baseline, support: support,
                                                split: split, trust: trust, chroma: chroma, background: background, amount: amount).cropped(to: extent)
        // R8 broad sheen, chromatic only (on grey cloth it stays in the envelope).
        var sheen = zero, sheenWeight = zero
        if dye != nil {
            let broadRadius = (16 + 64 * min(max(foldSize, 0), 1)) * scale
            let near3 = blur(morphology(grown, "CIMorphologyMaximum", radius: max(3 * scale, 1)), radius: max(scale, 0.7)).applyingFilter("CIColorClamp")
            let away = multiplied(trust, inverted(near3))
            let fade = thresholded(blur(away, radius: broadRadius), at: 0.02, softness: 0.08)
            sheen = multiplied(normalisedBlur(ImageArithmetic.glossSpecularPart(split).cropped(to: extent), over: away, radius: broadRadius), fade)
            sheenWeight = multiplied(chroma, trust)
        }
        if debug != nil {
            print("[fabric-debug] gloss on: " + (dye.map { String(format: "chromatic dye (%.3f %.3f %.3f) det %.2f", $0.x, $0.y, $0.z, 3 * ($0 * $0).sum() - 1) } ?? "achromatic"))
            debug?("gloss-seeds", seeds); debug?("gloss-hard", hardDilated); debug?("gloss-support", support)
            debug?("gloss-trust", trust); debug?("gloss-matte", matte); debug?("gloss-sheen", scaled(sheen, by: 10, alpha: 1))
        }
        return (matte, sheen, sheenWeight)
    }

    /// Straightens creases in clothing. A crease is shading: the same dye made
    /// lighter or darker by the fold. So only brightness between a fine scale
    /// (weave, stitching) and a broad one (the body's form, set by `foldSize`)
    /// is divided out, and colour, finer detail and broad light stay.
    ///
    /// Averages are taken over the fabric alone (normalised convolution), so
    /// skin, background and prints never bleed in; prints, logos and seams of a
    /// different colour or with hard edges are left untouched.
    func straightenFabric(_ image: CIImage, mask: CIImage, amount: Double, foldSize: Double, scale: Double,
                          debug: ((String, CIImage) -> Void)? = nil) -> CIImage {
        if let gloss = creaseSpecular(image, mask: mask, amount: amount, foldSize: foldSize, scale: scale, debug: debug) {
            let straight = straightenFabric(gloss.matte, mask: mask, amount: amount, foldSize: foldSize, scale: scale,
                                            pass: 1, within: nil, pileSheen: false, debug: debug)
            return ImageArithmetic.glossAddWhite(straight, gloss.sheen, weight: gloss.sheenWeight, amount: min(max(amount, 0), 1))
                .cropped(to: image.extent)
        }
        return straightenFabric(image, mask: mask, amount: amount, foldSize: foldSize, scale: scale, pass: 1, within: nil, debug: debug)
    }

    /// `within`: where an earlier pass straightened (its strength); a later
    /// pass acts only there, so prints the first pass left alone stay so.
    /// `pileSheen`: look for velvet's pale sheen (off after the gloss pass,
    /// which has taken white highlights out already).
    private func straightenFabric(_ image: CIImage, mask: CIImage, amount: Double, foldSize: Double, scale: Double,
                                  pass: Int, within: CIImage?, pileSheen: Bool = true,
                                  debug: ((String, CIImage) -> Void)?) -> CIImage {
        let extent = image.extent
        let amount = min(max(amount, 0), 1)
        guard amount > 0 else { return image }
        let broadRadius = (16 + 64 * min(max(foldSize, 0), 1)) * scale
        var fineRadius = max(2.5 * scale, 1)
        let luma = lumaImage(image).cropped(to: extent)

        func averaged(_ x: CIImage, over weight: CIImage, radius: Double) -> CIImage {
            ImageArithmetic.ratio(blur(multiplied(x, weight), radius: radius), blur(weight, radius: radius))
                .cropped(to: extent)
        }

        // The garment may be made of more than one fabric colour: colour-blocked,
        // two-tone, striped, checked or printed. Its main colours are found over
        // the whole garment. The crease shading is estimated within each colour
        // on its own (so a stripe never averages with its neighbour), giving one
        // smooth crease field, which is then applied to everything, including
        // the edges between colours. Colours covering only a small part of the
        // garment (a logo) are not used for the estimate; a large one is left
        // as it is, a small one takes the shading of the cloth around it.
        var denoised = blur(image, radius: max(1.5 * scale, 1))
        var softLuma = blur(luma, radius: max(1.5 * scale, 1))
        // Edges (between colours, printed text, seams, buttons): far stronger
        // fine-scale contrast, in brightness or colour, than weave or a soft
        // fold produces. Not used for the estimate.
        // Averaged over a few pixels so sensor noise in dark cloth is not edges.
        let lumaEdges = thresholded(boxBlur(ImageArithmetic.relativeDifference(luma, blur(luma, radius: 1.5 * scale)),
                                            radius: max(2 * scale, 1)), at: 0.3, softness: 0.1)
        let colourEdges = thresholded(boxBlur(ImageArithmetic.chromaDistance(denoised, blur(denoised, radius: 2 * scale)),
                                              radius: max(2 * scale, 1)), at: 0.04, softness: 0.02)
        var edges = morphology(maximum(lumaEdges, colourEdges), "CIMorphologyMaximum", radius: max(scale, 1))
        var detectRadius = max(4 * scale, 1.5)
        var found = fabricColours(denoised, luma: softLuma, mask: mask, edges: edges)
        // Knits, ribs, corduroy and tweed: brightness edges (the shadows
        // between stitches) over much of the cloth with no change of colour.
        let shadowShare = maskedMean(multiplied(lumaEdges, inverted(colourEdges)), mask: mask)
        // A cloth of a single colour with edges over a quarter of it is
        // textured too (deep stitch shadows in a chunky knit also read as a
        // change of colour, being nearly black).
        let finePattern = found.edgeShare > 0.5 || shadowShare > 0.2 || (found.edgeShare > 0.25 && found.fabricCount == 1)
        let linearSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        var texture: CIImage?
        if finePattern {
            // A fine pattern or texture (pinstripes, small checks, tweed, knit):
            // edges almost everywhere. Treat it like weave: measure at a scale
            // above the pattern, where it averages to one even colour.
            // Broad folds (a large fold size: coats, fur) leave room to measure
            // coarser still, above long fur or pile clumps.
            let coarse = max(6 * scale, 2, 0.4 * broadRadius - 12 * scale)
            // Averages at this scale reach well past the garment's edge, so
            // they are taken over the garment alone: the background must not
            // make its border look like a print.
            func local(_ x: CIImage) -> CIImage { averaged(x, over: mask, radius: coarse) }
            // Local contrast of the pattern, relative to its brightness.
            texture = local(ImageArithmetic.relativeDifference(luma, local(luma), floor: 0.0005))
            fineRadius = coarse
            detectRadius = max(8 * scale, 3, coarse * 4 / 3)
            denoised = local(image)
            softLuma = local(luma)
            // Prints still stand out at this scale, as a step in brightness
            // or colour far beyond what a fold makes.
            let printEdges = maximum(
                thresholded(boxBlur(ImageArithmetic.relativeDifference(softLuma, local(softLuma)),
                                    radius: max(2 * scale, 1)), at: 0.3, softness: 0.1),
                thresholded(boxBlur(ImageArithmetic.chromaDistance(denoised, local(denoised)),
                                    radius: max(2 * scale, 1)), at: 0.04, softness: 0.02))
            edges = morphology(printEdges, "CIMorphologyMaximum", radius: coarse / 2)
            // At this scale a print's own rows or letters blur into a patch
            // that can look like cloth, so a fabric must cover more (8%).
            found = fabricColours(denoised, luma: softLuma, mask: mask, edges: edges, fabricShare: 0.08)
        }
        let centres = found.centres
        if debug != nil {
            print(String(format: "[fabric-debug] edge share %.2f, shadow share %.2f, fine pattern %@, colours %d, fabrics %d, sheen %d: %@",
                         found.edgeShare, shadowShare, finePattern ? "yes" : "no", centres.count, found.fabricCount, found.sheenOf.count,
                         centres.map { String(format: "(%.2f %.2f %.2f)", $0.x, $0.y, $0.z) }.joined(separator: " ")))
            debug?("edges", edges)
        }
        // Prints keep centres of their own, so they are never the nearest
        // match for cloth; only the fabrics (the first ones) are estimated.
        // A fabric's sheen (velvet catching the light) counts as that fabric.
        var members = (0..<found.fabricCount).compactMap { index -> CIImage? in
            guard var member = ImageArithmetic.fabricMembership(denoised, luma: softLuma, centres: centres, index: index)?
                .cropped(to: extent) else { return nil }
            for (j, i) in found.sheenOf where i == index && pileSheen {
                if let sheen = ImageArithmetic.fabricMembership(denoised, luma: softLuma, centres: centres, index: j) {
                    member = added(member, sheen.cropped(to: extent))
                }
            }
            return member
        }
        if members.isEmpty { members = [CIImage(color: .white).cropped(to: extent)] }

        let full = CIImage(color: CIColor(red: CGFloat(amount * 0.95), green: CGFloat(amount * 0.95),
                                          blue: CGFloat(amount * 0.95))).cropped(to: extent)
        let white = CIImage(color: .white).cropped(to: extent)
        var gainSum: CIImage?, weightSum: CIImage?, sheenSum: CIImage?
        var mainTexture: Double?
        for (index, member) in members.enumerated() {
            debug?("member-\(index)", member)
            var weight = multiplied(multiplied(mask, member), inverted(edges))
            // The smooth fabric the creases sit on: a weighted average that
            // leaves out what differs from it (the creases themselves), refined
            // four times (wide creases need more). A plain average would include the crease and only soften
            // it. Creases are found on a smoother copy, so sensor noise in dark
            // fabric is not taken for them, and relative to the fabric's own
            // brightness, however dark (black cloth is a few percent of white).
            let fabricFine = fineRadius, fabricDetect = detectRadius
            if let texture {
                // In a fine pattern or knit, a print has a contrast of its own:
                // plain ink is flatter than the knit, text far busier. A fold
                // changes light and shade, not this ratio, so a contrast far
                // (over about 2×) from this fabric's usual is a print, and it
                // is left out with a margin as wide as the averages, so it keeps
                // nearly all of its own shading.
                let usual = max(maskedMean(texture, mask: weight), 1e-4)
                // A second "fabric" far busier or flatter than the main one
                // (text on fur, whose blurred rows look like a pale cloth) is a
                // print: it is left as it is.
                if index == 0 { mainTexture = usual }
                if debug != nil {
                    print(String(format: "[fabric-debug] fabric %d texture %.4f", index, usual))
                }
                if index > 0, let mainTexture, usual > 1.6 * mainTexture || usual < mainTexture / 1.6 { continue }
                let level = CIImage(color: CIColor(red: CGFloat(usual), green: CGFloat(usual), blue: CGFloat(usual),
                                                   alpha: 1, colorSpace: linearSpace)!).cropped(to: extent)
                let busier = thresholded(ImageArithmetic.relativeDifference(texture, level, floor: 1e-4),
                                         at: 1.0, softness: 0.25)
                let flatter = thresholded(ImageArithmetic.relativeDifference(level, texture, floor: 1e-4),
                                          at: 1.0, softness: 0.25)
                // (The margin stays as wide as a knit's even when broad folds
                // measure coarser, or a print would leave a wide band of fur
                // around it uncorrected.)
                let margin = min(fabricDetect + fabricFine, max(8 * scale, 3) + max(6 * scale, 2))
                weight = multiplied(weight, inverted(morphology(maximum(busier, flatter), "CIMorphologyMaximum",
                                                                radius: margin)))
            }
            func estimate(_ weight: CIImage) -> (fine: CIImage, detect: CIImage, broad: CIImage, trusted: CIImage) {
                let fine = averaged(luma, over: weight, radius: fabricFine)
                let detect = averaged(luma, over: weight, radius: fabricDetect)
                var broad = averaged(luma, over: weight, radius: broadRadius)
                var trusted = weight
                // A crease stands out from the smooth fabric by over about 5%.
                // Heavy texture (fur clumps) still varies by more than that at
                // this scale; there the bar is raised to its own spread, or
                // nearly everything would count as crease and none as fabric.
                var bar = 0.05
                if finePattern {
                    let spread = maskedMean(ImageArithmetic.relativeDifference(detect, broad, floor: 0.0005), mask: weight)
                    bar = max(0.05, 0.75 * spread)
                    if debug != nil { print(String(format: "[fabric-debug] fabric %d spread %.4f bar %.3f", index, spread, bar)) }
                }
                for _ in 0..<4 {
                    let crease = thresholded(ImageArithmetic.relativeDifference(detect, broad, floor: 0.0005),
                                             at: bar, softness: 0.8 * bar)
                    let flat = scaled(inverted(crease), by: 0.98, alpha: 1)
                    trusted = multiplied(weight, ImageArithmetic.addScaled(flat, flat, by: 0, plus: 0.02))
                    broad = averaged(luma, over: trusted, radius: broadRadius)
                }
                return (fine, detect, broad, trusted)
            }
            var (fine, detect, broad, trusted) = estimate(weight)
            // A fold darkens cloth a lot but lightens it only a little (it can
            // only face the light better). Far brighter than the smooth fabric
            // around it (over about 2.4×) is a print the colour test could not
            // tell apart (light text on a fine pattern, which averages to a
            // similar grey). It is taken out, with a margin as wide as the
            // averages so it does not brighten the cloth beside it, and the
            // fabric measured again without it; it then takes the shading of
            // the cloth around it, or none.
            let brightPrint = thresholded(ImageArithmetic.relativeDifference(detect, broad, floor: 0.0005),
                                          at: 1.4, softness: 0.3)
            weight = multiplied(weight, inverted(morphology(brightPrint, "CIMorphologyMaximum",
                                                            radius: fabricDetect)))
            (fine, detect, broad, trusted) = estimate(weight)
            // Velvet: where a fold turns the pile to the light it turns paler
            // as well as lighter, white added to the dye. That white is split
            // from the shade (colour against the smooth cloth around it) and
            // taken out first; the shade is then measured without it.
            if pileSheen && !finePattern && found.sheenOf.values.contains(index) {
                let sheen = ImageArithmetic.pileSheen(fine: averaged(image, over: weight, radius: fabricFine),
                                                      broad: averaged(image, over: trusted, radius: broadRadius)).cropped(to: extent)
                fine = difference(fine, sheen)
                let weightedSheen = ImageArithmetic.product(sheen, weight)
                sheenSum = sheenSum.map { added($0, weightedSheen) } ?? weightedSheen
                debug?("pile-sheen-\(index)", scaled(sheen, by: 20, alpha: 1))
            }
            // This fabric's crease correction as a grey gain, weighted by where
            // the fabric is.
            let gain = ImageArithmetic.shadingGain(white, fine: fine, broad: broad, amount: full)
            let weighted = ImageArithmetic.product(gain, weight)
            gainSum = gainSum.map { added($0, weighted) } ?? weighted
            weightSum = weightSum.map { added($0, weight) } ?? weight
        }
        guard let gainSum, let weightSum else { return image }
        // Spread the crease field over the few pixels with no estimate of their
        // own (edges between colours, seams, thin print), but not into large
        // prints: where little fabric is near, the gain fades to none.
        let reach = max(4 * scale, 1)
        let coverage = blur(weightSum, radius: reach)
        let filled = ImageArithmetic.ratio(blur(gainSum, radius: reach), coverage).cropped(to: extent)
        let direct = ImageArithmetic.ratio(gainSum, weightSum).cropped(to: extent)
        // Where the cloth has its own estimate, use it as it is (no extra blur);
        // the filled-in value only covers what has none.
        let own = scaled(weightSum, by: 2, alpha: 1).applyingFilter("CIColorClamp").cropped(to: extent)
        let gain = ImageArithmetic.addScaled(filled, ImageArithmetic.product(difference(direct, filled), own), by: 1)
            .cropped(to: extent)
        var strength = multiplied(scaled(maximum(coverage, weightSum), by: 3, alpha: 1).applyingFilter("CIColorClamp"), mask)
        if let within { strength = multiplied(strength, within) }
        debug?("weight", weightSum)
        debug?("gain", scaled(gain, by: 0.5, alpha: 1))
        debug?("strength", strength)
        var unlit = image
        if let sheenSum {
            // The sheen, spread and faded like the gain, taken out in proportion.
            let filledSheen = ImageArithmetic.ratio(blur(sheenSum, radius: reach), coverage).cropped(to: extent)
            let directSheen = ImageArithmetic.ratio(sheenSum, weightSum).cropped(to: extent)
            let sheen = ImageArithmetic.addScaled(filledSheen, ImageArithmetic.product(difference(directSheen, filledSheen), own), by: 1)
                .cropped(to: extent)
            unlit = ImageArithmetic.addScaled(image, ImageArithmetic.product(sheen, strength), by: -amount).cropped(to: extent)
        }
        let result = ImageArithmetic.applyGain(unlit, gain: gain, weight: strength).cropped(to: extent)
        // A fine pattern or knit is measured above its own scale, which takes
        // in a little of each crease's width too, so about a third of the
        // crease remains. A second pass on the result straightens that; the
        // texture is untouched either way. Its amount is squared, so a partial
        // setting stays about as partial as on plain cloth.
        if finePattern && pass == 1 {
            return straightenFabric(result, mask: mask, amount: amount * amount, foldSize: foldSize, scale: scale,
                                    pass: 2, within: strength, pileSheen: pileSheen, debug: nil)
        }
        return result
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
        let flyaways = Retouching.automaticFlyawayRemovalEnabled
        let needsPerson = (flyaways && (value(.flyawayRemoval) > 0 || overlay == .hairBand)) || overlay == .clothing
            || value(.dustRemoval) > 0
            || (value(.wrinkleReduction) > 0 && retouch[.fabricArea].isEmpty)
        let person = needsPerson ? subjectMasks.mask(.people, for: input, context: context, cacheKey: cacheKey) : nil
        if ProcessInfo.processInfo.environment["ROSINA_FLYAWAY_DEBUG"] != nil {
            print("[flyaway-debug] enabled \(flyaways) value \(value(.flyawayRemoval)) person \(person != nil) faces \(faces.count)")
        }

        if flyaways, let person, value(.flyawayRemoval) > 0 || overlay == .hairBand {
            // A close-up matte around each head: there, single loose hairs are
            // large enough for Vision to see.
            var detailed = person
            for face in faces {
                let box = face.box
                let w = Double(extent.width), h = Double(extent.height)
                let side = max(box.width * w, box.height * h) * 2.8
                let centre = CGPoint(x: (box.x + box.width / 2) * w, y: (1 - box.y - box.height * 0.35) * h)
                let area = CGRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side)
                if let close = subjectMasks.detailedPeopleMask(for: input, in: area, context: context, cacheKey: cacheKey) {
                    // Added to the whole matte, never replacing it: a close crop can miss
                    // a white shirt that the whole-photo matte found.
                    detailed = maximum(close.cropped(to: extent), detailed).cropped(to: extent)
                }
            }
            // Search only outside the silhouette, around the head. The body of
            // the hair is inside the silhouette and is never touched.
            let reach = retouch[.flyawayReach] / 100
            var band = maskBlend(CIImage(color: CIColor.black).cropped(to: extent),
                                 over: dilated(person, radius: (15 + 85 * reach) * scale), mask: person)
            if !faces.isEmpty, let head = regionMask(faces.map { FaceGeometry.headShape($0, reach: reach) }, feather: 20) {
                band = multiplied(band, head)
            }
            // Strands are removed only where they cross the backdrop: each must
            // be surrounded mostly by background, not by hair.
            let removal = removeStrands(image, region: band, background: inverted(detailed), person: detailed,
                                        sensitivity: max(value(.flyawayRemoval), 0.5), scale: scale)
            if overlay == .hairBand { overlayMask = removal.mask }
            if value(.flyawayRemoval) > 0 { image = removal.image }
            // Then the frizz along the outline itself (short, dense, curly), which
            // the strand test leaves: it is neither isolated nor a long line.
            var outline = dilated(person, radius: (15 + 85 * reach) * scale)
            if !faces.isEmpty, let head = regionMask(faces.map { FaceGeometry.headShape($0, reach: reach) }, feather: 20) {
                outline = multiplied(outline, head)
            }
            let frizz = removeFrizz(image, region: outline, person: detailed,
                                    sensitivity: max(value(.flyawayRemoval), 0.5), scale: scale)
            if overlay == .hairBand { overlayMask = maximum(removal.mask, frizz.mask) }
            if value(.flyawayRemoval) > 0 { image = frizz.image }
        }
        if let mask = strokeMask(retouch[.hairAssisted], extent: extent, feather: 2 * scale) {
            // Under the brush, every thin strand is removed and rebuilt from around it.
            let removal = removeStrands(image, region: mask, background: nil, sensitivity: 0.75, scale: scale)
            image = removal.image
            if overlay == .brush(.hairAssisted) { overlayMask = removal.mask }
        }
        if let mask = strokeMask(retouch[.hairManual], extent: extent, feather: 2 * scale) {
            image = healed(image, target: mask, scale: scale)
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
            image = straightenFabric(image, mask: clothing, amount: value(.wrinkleReduction),
                                     foldSize: retouch[.foldSize] / 100, scale: scale)
        }

        // ---- Magic Studio: removal ----
        if value(.dustRemoval) > 0 {
            // Only isolated specks on smooth areas (sensor dust, lint on a
            // backdrop or sky); never fine detail such as lace, braids or weave,
            // and never on people.
            image = removeDust(image, sensitivity: value(.dustRemoval), avoid: person, scale: scale).image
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
