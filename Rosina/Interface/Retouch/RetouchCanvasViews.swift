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
///
/// Zoom with the buttons, ⌘+/⌘−, a pinch or ⌘-scroll; pan by scrolling, or by
/// dragging with the hand (button, or hold Space). The brush keeps its size on
/// screen, so zooming in paints finer strokes: single hairs can be traced.
struct BrushCanvasView: View {
    @EnvironmentObject private var develop: DevelopViewModel
    let image: NSImage
    /// Receives each finished stroke.
    let onStroke: (BrushStroke) -> Void
    @State private var current: [CGPoint] = []
    /// Magnification relative to fitting the whole photograph.
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var pinchStart: CGFloat?
    @State private var panStart: CGSize?
    @State private var handTool = false
    @State private var spaceHeld = false
    @State private var hovering = false
    @State private var monitors: [Any] = []
    @State private var viewSize: CGSize = .zero

    private var panning: Bool { handTool || spaceHeld }

    var body: some View {
        GeometryReader { geometry in
            let fit = fittedFrame(for: image.size, in: geometry.size)
            let frame = zoomedFrame(fit, in: geometry.size)
            let screenRadius = CGFloat(develop.brushRadius) * max(fit.width, fit.height)
            ZStack(alignment: .topLeading) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(percent(fit) > 200 ? .none : .high)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                Path { path in
                    guard let first = current.first else { return }
                    path.move(to: first)
                    for point in current.dropFirst() { path.addLine(to: point) }
                    if current.count == 1 { path.addLine(to: first) }
                }
                .stroke(Theme.accent.opacity(0.55), style: StrokeStyle(lineWidth: screenRadius * 2, lineCap: .round, lineJoin: .round))
                .allowsHitTesting(false)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if panning {
                            let start = panStart ?? pan
                            panStart = start
                            pan = CGSize(width: start.width + value.translation.width,
                                         height: start.height + value.translation.height)
                            return
                        }
                        guard frame.contains(value.location) else { return }
                        if let last = current.last, hypot(last.x - value.location.x, last.y - value.location.y) < 2 { return }
                        current.append(value.location)
                    }
                    .onEnded { _ in
                        if panStart != nil { panStart = nil; pan = clampedPan(pan, fit: fit, in: geometry.size); return }
                        guard frame.width > 0, frame.height > 0, !current.isEmpty else { return }
                        let points = current.map {
                            CurvePoint(x: Double(($0.x - frame.minX) / frame.width),
                                       y: Double(($0.y - frame.minY) / frame.height))
                        }
                        current = []
                        // Same size on screen: a finer stroke on the photograph when zoomed in.
                        onStroke(BrushStroke(points: points, radius: develop.brushRadius / Double(zoom)))
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        let start = pinchStart ?? zoom
                        pinchStart = start
                        setZoom(start * value.magnification, fit: fit, in: geometry.size)
                    }
                    .onEnded { _ in pinchStart = nil }
            )
            .onContinuousHover { phase in
                if case .active = phase { hovering = true } else { hovering = false }
            }
            .overlay(alignment: .bottomTrailing) {
                ZoomControls(percent: percent(fit),
                             zoomOut: { setZoom(zoom / 1.5, fit: fit, in: geometry.size) },
                             zoomIn: { setZoom(zoom * 1.5, fit: fit, in: geometry.size) },
                             fit: { zoom = 1; pan = .zero },
                             actual: { setZoom(actualPixelsZoom(fit), fit: fit, in: geometry.size) },
                             extra: AnyView(
                                Toggle(isOn: $handTool) { Image(systemName: "hand.raised").font(.system(size: 13)) }
                                    .toggleStyle(.button)
                                    .help("Pan: drag to move around the zoomed photograph (or hold Space)")))
                    .padding(10)
            }
            .onReceive(NotificationCenter.default.publisher(for: .rosinaZoomIn)) { _ in setZoom(zoom * 1.5, fit: fit, in: geometry.size) }
            .onReceive(NotificationCenter.default.publisher(for: .rosinaZoomOut)) { _ in setZoom(zoom / 1.5, fit: fit, in: geometry.size) }
            .onReceive(NotificationCenter.default.publisher(for: .rosinaZoomFit)) { _ in zoom = 1; pan = .zero }
            .onReceive(NotificationCenter.default.publisher(for: .rosinaZoomActual)) { _ in
                setZoom(actualPixelsZoom(fit), fit: fit, in: geometry.size)
            }
            .onAppear { viewSize = geometry.size }
            .onChange(of: geometry.size) { _, size in viewSize = size }
        }
        .padding(20)
        .background(Theme.background)
        .onAppear(perform: installMonitors)
        .onDisappear(perform: removeMonitors)
    }

    /// Where the photograph is drawn at the current zoom and pan.
    private func zoomedFrame(_ fit: CGRect, in size: CGSize) -> CGRect {
        let width = fit.width * zoom, height = fit.height * zoom
        let offset = clampedPan(pan, fit: fit, in: size)
        return CGRect(x: size.width / 2 + offset.width - width / 2, y: size.height / 2 + offset.height - height / 2,
                      width: width, height: height)
    }

    /// Keeps the photograph covering the view while zoomed in.
    private func clampedPan(_ pan: CGSize, fit: CGRect, in size: CGSize) -> CGSize {
        let limitX = max(0, (fit.width * zoom - size.width) / 2)
        let limitY = max(0, (fit.height * zoom - size.height) / 2)
        return CGSize(width: min(max(pan.width, -limitX), limitX), height: min(max(pan.height, -limitY), limitY))
    }

    /// Zooms about the centre of the view, keeping the same spot in the middle.
    private func setZoom(_ value: CGFloat, fit: CGRect, in size: CGSize) {
        let maximum = max(1, actualPixelsZoom(fit) * 16)
        let target = min(max(value, 1), maximum)
        let ratio = target / max(zoom, 0.0001)
        let offset = clampedPan(pan, fit: fit, in: size)
        zoom = target
        pan = clampedPan(CGSize(width: offset.width * ratio, height: offset.height * ratio), fit: fit, in: size)
    }

    private var pixelWidth: CGFloat {
        if let rep = image.representations.first, rep.pixelsWide > 0 { return CGFloat(rep.pixelsWide) }
        return image.size.width
    }

    private var backingScale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

    /// The zoom at which one photograph pixel fills one screen pixel.
    private func actualPixelsZoom(_ fit: CGRect) -> CGFloat {
        guard fit.width > 0 else { return 1 }
        return pixelWidth / (fit.width * backingScale)
    }

    /// Screen pixels per photograph pixel, as a percentage.
    private func percent(_ fit: CGRect) -> Double {
        guard pixelWidth > 0 else { return 100 }
        return Double(fit.width * zoom * backingScale / pixelWidth * 100)
    }

    /// Scrolling pans (⌘-scroll zooms) and Space held down pans, while the
    /// pointer is over the canvas.
    private func installMonitors() {
        removeMonitors()
        if let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { event in
            guard hovering else { return event }
            let fit = fittedFrame(for: image.size, in: viewSize)
            if event.modifierFlags.contains(.command) {
                setZoom(zoom * (event.scrollingDeltaY > 0 ? 1.1 : 1 / 1.1), fit: fit, in: viewSize)
            } else {
                let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
                pan = clampedPan(CGSize(width: pan.width + event.scrollingDeltaX * step,
                                        height: pan.height + event.scrollingDeltaY * step), fit: fit, in: viewSize)
            }
            return nil
        }) { monitors.append(scroll) }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp], handler: { event in
            guard event.keyCode == 49, hovering || spaceHeld else { return event }   // Space
            spaceHeld = event.type == .keyDown
            return nil
        }) { monitors.append(keys) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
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

/// Spot removal: click to remove a spot; drag a source circle to choose where
/// it is copied from. Circles are drawn on the whole, unrotated photograph.
struct SpotCanvasView: View {
    @EnvironmentObject private var develop: DevelopViewModel
    let image: NSImage
    @State private var draggingSource: UUID?

    var body: some View {
        GeometryReader { geometry in
            let frame = fittedFrame(for: image.size, in: geometry.size)
            let longest = max(frame.width, frame.height)
            ZStack(alignment: .topLeading) {
                Image(nsImage: image)
                    .resizable()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                ForEach(develop.settings.spots) { spot in
                    let target = CGPoint(x: frame.minX + spot.x * frame.width, y: frame.minY + spot.y * frame.height)
                    let source = CGPoint(x: frame.minX + spot.sourceX * frame.width, y: frame.minY + spot.sourceY * frame.height)
                    let radius = CGFloat(spot.radius) * longest
                    let isSelected = develop.selectedSpotID == spot.id
                    Path { path in
                        path.move(to: source)
                        path.addLine(to: target)
                    }
                    .stroke(Color.white.opacity(isSelected ? 0.6 : 0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .allowsHitTesting(false)
                    Circle()
                        .strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0.5), lineWidth: isSelected ? 2 : 1)
                        .frame(width: radius * 2, height: radius * 2)
                        .position(target)
                        .onTapGesture { develop.selectedSpotID = spot.id }
                    Circle()
                        .strokeBorder(Color.white.opacity(isSelected ? 0.7 : 0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 2]))
                        .frame(width: radius * 2, height: radius * 2)
                        .contentShape(Circle())
                        .position(source)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    draggingSource = spot.id
                                    develop.selectedSpotID = spot.id
                                    develop.moveSpotSource(spot.id,
                                                           x: Double((value.location.x - frame.minX) / frame.width),
                                                           y: Double((value.location.y - frame.minY) / frame.height))
                                }
                                .onEnded { _ in
                                    draggingSource = nil
                                    develop.commit("Move Spot Source")
                                }
                        )
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                SpatialTapGesture().onEnded { value in
                    guard frame.contains(value.location), frame.width > 0, frame.height > 0 else { return }
                    // A tap on an existing spot selects it (handled above); elsewhere adds a spot.
                    let x = Double((value.location.x - frame.minX) / frame.width)
                    let y = Double((value.location.y - frame.minY) / frame.height)
                    let hit = develop.settings.spots.contains { spot in
                        hypot((spot.x - x) * Double(frame.width), (spot.y - y) * Double(frame.height)) <= spot.radius * Double(longest)
                            || hypot((spot.sourceX - x) * Double(frame.width), (spot.sourceY - y) * Double(frame.height)) <= spot.radius * Double(longest)
                    }
                    if !hit {
                        develop.addSpot(x: x, y: y, aspect: Double(frame.width / frame.height))
                    }
                }
            )
        }
        .padding(20)
        .background(Theme.background)
    }
}
