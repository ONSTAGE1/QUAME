import SwiftUI
import AppKit
import RosinaDevelop

/// The crop tool: shows the whole (uncropped) image with a draggable crop
/// rectangle. Drag inside to move it; drag a corner to resize it.
struct CropEditorView: View {
    @EnvironmentObject private var develop: DevelopViewModel
    let image: NSImage
    @State private var startRect: CropRect?

    private enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    var body: some View {
        GeometryReader { geometry in
            let frame = imageFrame(in: geometry.size)
            let crop = develop.settings.crop.clamped
            let rect = CGRect(x: frame.minX + crop.x * frame.width, y: frame.minY + crop.y * frame.height,
                              width: crop.width * frame.width, height: crop.height * frame.height)
            ZStack(alignment: .topLeading) {
                Image(nsImage: image)
                    .resizable()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)

                // Dim everything outside the crop.
                Path { path in
                    path.addRect(frame)
                    path.addRect(rect)
                }
                .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                // Border and rule-of-thirds guides.
                Path { path in
                    path.addRect(rect)
                    for step in 1..<3 {
                        let fraction = CGFloat(step) / 3
                        path.move(to: CGPoint(x: rect.minX + fraction * rect.width, y: rect.minY))
                        path.addLine(to: CGPoint(x: rect.minX + fraction * rect.width, y: rect.maxY))
                        path.move(to: CGPoint(x: rect.minX, y: rect.minY + fraction * rect.height))
                        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + fraction * rect.height))
                    }
                }
                .stroke(Theme.accent.opacity(0.85), lineWidth: 1)
                .allowsHitTesting(false)

                // Move handle: the crop area itself.
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .gesture(dragGesture(frame: frame) { start, dx, dy in
                        CropRect(x: start.x + dx, y: start.y + dy, width: start.width, height: start.height).clamped
                    })

                ForEach(Corner.allCases, id: \.self) { corner in
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 14, height: 14)
                        .padding(8)
                        .contentShape(Rectangle())
                        .position(position(of: corner, in: rect))
                        .gesture(dragGesture(frame: frame) { start, dx, dy in
                            resized(start, corner: corner, dx: dx, dy: dy, frame: frame)
                        })
                }
            }
        }
        .padding(24)
        .background(Theme.background)
    }

    /// The rectangle the image occupies when fitted into the available space.
    private func imageFrame(in size: CGSize) -> CGRect {
        let imageSize = image.size
        guard imageSize.width > 0, imageSize.height > 0, size.width > 0, size.height > 0 else { return .zero }
        let scale = min(size.width / imageSize.width, size.height / imageSize.height)
        let width = imageSize.width * scale, height = imageSize.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private func position(of corner: Corner, in rect: CGRect) -> CGPoint {
        switch corner {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    private func dragGesture(frame: CGRect, _ transform: @escaping (CropRect, Double, Double) -> CropRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard frame.width > 0, frame.height > 0 else { return }
                let start = startRect ?? develop.settings.crop.clamped
                if startRect == nil { startRect = start }
                develop.settings.crop = transform(start, Double(value.translation.width / frame.width),
                                                  Double(value.translation.height / frame.height))
            }
            .onEnded { _ in
                startRect = nil
                develop.commit("Crop")
            }
    }

    private func resized(_ start: CropRect, corner: Corner, dx: Double, dy: Double, frame: CGRect) -> CropRect {
        let minimum = 0.05
        var left = start.x, top = start.y
        var right = start.x + start.width, bottom = start.y + start.height
        switch corner {
        case .topLeft: left += dx; top += dy
        case .topRight: right += dx; top += dy
        case .bottomLeft: left += dx; bottom += dy
        case .bottomRight: right += dx; bottom += dy
        }
        left = min(max(left, 0), right - minimum)
        top = min(max(top, 0), bottom - minimum)
        right = max(min(right, 1), left + minimum)
        bottom = max(min(bottom, 1), top + minimum)

        // Keep the chosen aspect ratio by shrinking towards the fixed corner.
        if let pixelRatio = develop.cropAspectRatio, frame.width > 0, frame.height > 0 {
            let ratio = pixelRatio / Double(frame.width / frame.height)    // in normalised units
            var width = right - left, height = bottom - top
            if width / height > ratio { width = height * ratio } else { height = width / ratio }
            switch corner {
            case .topLeft: left = right - width; top = bottom - height
            case .topRight: right = left + width; top = bottom - height
            case .bottomLeft: left = right - width; bottom = top + height
            case .bottomRight: right = left + width; bottom = top + height
            }
        }
        return CropRect(x: left, y: top, width: right - left, height: bottom - top).clamped
    }
}
