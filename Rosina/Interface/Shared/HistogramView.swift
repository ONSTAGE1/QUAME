import SwiftUI
import AppKit
import RosinaCatalogue
import RosinaDevelop

/// Red, green and blue histograms drawn on top of each other (overlaps turn
/// grey to white), with clipping warnings and the capture settings beneath.
struct HistogramView: View {
    let image: NSImage?
    var photo: PhotoRecord?
    @State private var histogram: Histogram?

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .top) {
                Theme.chrome
                Canvas { context, size in
                    // Five tonal zones, as faint dividers.
                    for zone in 1..<5 {
                        var line = Path()
                        let x = size.width * CGFloat(zone) / 5
                        line.move(to: CGPoint(x: x, y: 0))
                        line.addLine(to: CGPoint(x: x, y: size.height))
                        context.stroke(line, with: .color(Color.white.opacity(0.06)), lineWidth: 1)
                    }
                    guard let histogram else { return }
                    context.blendMode = .plusLighter
                    let channels: [([Int], Color)] = [
                        (histogram.red, Color(red: 0.62, green: 0.16, blue: 0.16)),
                        (histogram.green, Color(red: 0.16, green: 0.52, blue: 0.16)),
                        (histogram.blue, Color(red: 0.20, green: 0.26, blue: 0.70)),
                    ]
                    for (bins, color) in channels {
                        let heights = histogram.normalised(bins)
                        var shape = Path()
                        shape.move(to: CGPoint(x: 0, y: size.height))
                        for (index, height) in heights.enumerated() {
                            let x = size.width * CGFloat(index) / CGFloat(heights.count - 1)
                            shape.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(height) * 0.92)))
                        }
                        shape.addLine(to: CGPoint(x: size.width, y: size.height))
                        shape.closeSubpath()
                        context.fill(shape, with: .color(color))
                    }
                }
                HStack {
                    clipIndicator(active: (histogram?.clippedShadows ?? 0) > 0.002, help: "Shadows clipped")
                    Spacer()
                    clipIndicator(active: (histogram?.clippedHighlights ?? 0) > 0.002, help: "Highlights clipped")
                }
                .padding(5)
            }
            .frame(height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 2))

            Text(captureSummary)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .task(id: image.map(ObjectIdentifier.init)) {
            histogram = nil
            guard let image, let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let computed = await Task.detached(priority: .utility) { Self.measure(cgImage) }.value
            if !Task.isCancelled { histogram = computed }
        }
    }

    private func clipIndicator(active: Bool, help: String) -> some View {
        TriangleShape()
            .fill(active ? Theme.accent : Theme.textTertiary.opacity(0.5))
            .frame(width: 9, height: 7)
            .help(help)
    }

    private var captureSummary: String {
        guard let photo else { return " " }
        var parts: [String] = []
        if let iso = photo.iso { parts.append("ISO \(iso)") }
        if let focal = photo.focalLength { parts.append("\(Int(focal.rounded())) mm") }
        if let aperture = photo.aperture {
            parts.append(aperture == aperture.rounded() ? "f/\(Int(aperture))" : String(format: "f/%.1f", aperture))
        }
        if let shutter = photo.shutterSpeed, shutter > 0 {
            parts.append(shutter >= 1 ? String(format: "%g sec", shutter) : "1/\(Int((1 / shutter).rounded())) sec")
        }
        return parts.isEmpty ? " " : parts.joined(separator: "     ")
    }

    /// Draws the image into a small sRGB bitmap and counts it.
    nonisolated static func measure(_ image: CGImage) -> Histogram? {
        let scale = min(1, 320 / Double(max(image.width, image.height)))
        let width = max(Int(Double(image.width) * scale), 1), height = max(Int(Double(image.height) * scale), 1)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Histogram(rgba: pixels, pixelCount: width * height) : nil
    }
}
