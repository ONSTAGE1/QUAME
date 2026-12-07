import SwiftUI
import AppKit
import RosinaDevelop

/// The rectangle an image occupies when fitted into a space.
func fittedFrame(for imageSize: CGSize, in size: CGSize) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0, size.width > 0, size.height > 0 else { return .zero }
    let scale = min(size.width / imageSize.width, size.height / imageSize.height)
    let width = imageSize.width * scale, height = imageSize.height * scale
    return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
}

/// Painting surface for the retouching brushes. The image shown here is the
/// unrotated, uncropped photograph, so each stroke is stored in the
/// photograph's own coordinates.
struct BrushCanvasView: View {
    @EnvironmentObject private var develop: DevelopViewModel
    let image: NSImage
    let layer: BrushLayer
    @State private var current: [CGPoint] = []

    var body: some View {
        GeometryReader { geometry in
            let frame = fittedFrame(for: image.size, in: geometry.size)
            let radius = CGFloat(develop.brushRadius) * max(frame.width, frame.height)
            ZStack(alignment: .topLeading) {
                Image(nsImage: image)
                    .resizable()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                Path { path in
                    guard let first = current.first else { return }
                    path.move(to: first)
                    for point in current.dropFirst() { path.addLine(to: point) }
                    if current.count == 1 { path.addLine(to: first) }
                }
                .stroke(Theme.accent.opacity(0.55), style: StrokeStyle(lineWidth: radius * 2, lineCap: .round, lineJoin: .round))
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard frame.contains(value.location) else { return }
                        if let last = current.last, hypot(last.x - value.location.x, last.y - value.location.y) < 2 { return }
                        current.append(value.location)
                    }
                    .onEnded { _ in
                        guard frame.width > 0, frame.height > 0, !current.isEmpty else { return }
                        let points = current.map {
                            CurvePoint(x: Double(($0.x - frame.minX) / frame.width),
                                       y: Double(($0.y - frame.minY) / frame.height))
                        }
                        current = []
                        develop.addStroke(BrushStroke(points: points, radius: develop.brushRadius), to: layer)
                    }
            )
        }
        .padding(20)
        .background(Theme.background)
    }
}

/// Before/after comparison with a draggable divider.
struct CompareSliderView: View {
    let before: NSImage
    let after: NSImage
    @State private var split: CGFloat = 0.5

    var body: some View {
        GeometryReader { geometry in
            let frame = fittedFrame(for: after.size, in: geometry.size)
            let dividerX = frame.minX + split * frame.width
            ZStack(alignment: .topLeading) {
                Image(nsImage: after)
                    .resizable()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                Image(nsImage: before)
                    .resizable()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .mask(alignment: .topLeading) {
                        Rectangle()
                            .frame(width: max(dividerX, 0), height: geometry.size.height)
                    }
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 2, height: frame.height)
                    .position(x: dividerX, y: frame.midY)
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 26, height: 26)
                    .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.black))
                    .position(x: dividerX, y: frame.midY)
                label("BEFORE").position(x: frame.minX + 44, y: frame.minY + 18)
                label("AFTER").position(x: frame.maxX - 40, y: frame.minY + 18)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard frame.width > 0 else { return }
                    split = min(max((value.location.x - frame.minX) / frame.width, 0), 1)
                }
            )
        }
        .padding(20)
        .background(Theme.background)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .tracking(1.3)
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Theme.panel.opacity(0.85)))
    }
}
