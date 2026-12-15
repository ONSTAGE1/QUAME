import SwiftUI
import AppKit

/// An image viewer with on-screen zoom buttons: pinch, ⌘+/⌘− or the buttons
/// to zoom, drag or scroll to pan, double-click to switch between fit and 100%.
struct ZoomableImageView: View {
    let image: NSImage
    @StateObject private var zoom = ZoomState()

    var body: some View {
        ZoomableScrollView(image: image, state: zoom)
            .overlay(alignment: .bottomTrailing) {
                ZoomControls(percent: zoom.percent,
                             zoomOut: { zoom.coordinator?.zoom(by: 1 / 1.5) },
                             zoomIn: { zoom.coordinator?.zoom(by: 1.5) },
                             fit: { zoom.coordinator?.zoomToFit() },
                             actual: { zoom.coordinator?.zoomToActualSize() })
                    .padding(12)
            }
    }
}

/// What the zoom buttons show and act on.
@MainActor
final class ZoomState: ObservableObject {
    /// Image pixels per screen pixel, as a percentage (100 = actual pixels).
    @Published var percent: Double = 100
    weak var coordinator: ZoomableScrollView.Coordinator?
}

/// Floating zoom bar: out, current percentage, in, fit, actual pixels.
struct ZoomControls: View {
    let percent: Double
    let zoomOut: () -> Void
    let zoomIn: () -> Void
    let fit: () -> Void
    let actual: () -> Void
    var extra: AnyView? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let extra { extra; divider }
            icon("minus.magnifyingglass", "Zoom Out (⌘−)", zoomOut)
            Text("\(Int(percent.rounded()))%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .frame(minWidth: 40)
                .help("Current zoom (100% = actual pixels)")
            icon("plus.magnifyingglass", "Zoom In (⌘=)", zoomIn)
            divider
            Button("Fit", action: fit).help("Zoom to Fit (⌘0)")
            Button("100%", action: actual).help("Zoom to 100% (⌥⌘1)")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
    }

    private var divider: some View { Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 14) }

    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 13)).frame(width: 22, height: 20) }
            .help(help)
    }
}

/// The NSScrollView behind ZoomableImageView.
struct ZoomableScrollView: NSViewRepresentable {
    let image: NSImage
    let state: ZoomState

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        let clipView = CenteringClipView()
        clipView.drawsBackground = false
        scrollView.contentView = clipView
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.02
        scrollView.maxMagnification = 16

        let imageView = NSImageView()
        imageView.imageScaling = .scaleAxesIndependently
        imageView.imageFrameStyle = .none
        imageView.isEditable = false
        scrollView.documentView = imageView

        let coordinator = context.coordinator
        coordinator.scrollView = scrollView
        coordinator.imageView = imageView
        coordinator.state = state
        state.coordinator = coordinator

        let doubleClick = NSClickGestureRecognizer(target: coordinator,
                                                   action: #selector(Coordinator.handleDoubleClick(_:)))
        doubleClick.numberOfClicksRequired = 2
        scrollView.addGestureRecognizer(doubleClick)

        let pan = NSPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        scrollView.addGestureRecognizer(pan)

        coordinator.startObserving()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.show(image)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.stopObserving()
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var scrollView: NSScrollView?
        weak var imageView: NSImageView?
        weak var state: ZoomState?
        private var currentImage: NSImage?
        private var isFitted = true
        private var observers: [NSObjectProtocol] = []

        func show(_ image: NSImage) {
            guard image !== currentImage, let scrollView, let imageView else { return }
            currentImage = image
            // Size the document in points so that magnification 1.0 maps one
            // image pixel to one screen pixel.
            let scale = scrollView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            var pixelWidth = image.size.width
            var pixelHeight = image.size.height
            if let representation = image.representations.first,
               representation.pixelsWide > 0, representation.pixelsHigh > 0 {
                pixelWidth = CGFloat(representation.pixelsWide)
                pixelHeight = CGFloat(representation.pixelsHigh)
            }
            let frame = NSRect(x: 0, y: 0, width: pixelWidth / scale, height: pixelHeight / scale)
            imageView.image = image
            // A re-render of the same photograph (same size) keeps the current
            // zoom and position, so the view does not jump while editing.
            if imageView.frame.size == frame.size && imageView.frame.width > 0 { return }
            imageView.frame = frame
            isFitted = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.zoomToFit() }
            }
        }

        func zoomToFit() {
            guard let scrollView, let imageView else { return }
            let content = scrollView.bounds.size
            let document = imageView.frame.size
            guard content.width > 0, content.height > 0, document.width > 0, document.height > 0 else { return }
            let fit = min(content.width / document.width, content.height / document.height)
            scrollView.magnification = min(max(fit, scrollView.minMagnification), scrollView.maxMagnification)
            isFitted = true
        }

        func zoomToActualSize(centredAt point: NSPoint? = nil) {
            guard let scrollView, let imageView else { return }
            let centre = point ?? NSPoint(x: imageView.frame.midX, y: imageView.frame.midY)
            scrollView.setMagnification(1, centeredAt: centre)
            isFitted = false
        }

        func zoom(by factor: CGFloat) {
            guard let scrollView else { return }
            let clip = scrollView.contentView.bounds
            let centre = NSPoint(x: clip.midX, y: clip.midY)
            let target = min(max(scrollView.magnification * factor, scrollView.minMagnification),
                             scrollView.maxMagnification)
            scrollView.setMagnification(target, centeredAt: centre)
            isFitted = false
        }

        @objc func handleDoubleClick(_ recognizer: NSClickGestureRecognizer) {
            guard let imageView else { return }
            if isFitted {
                zoomToActualSize(centredAt: recognizer.location(in: imageView))
            } else {
                zoomToFit()
            }
        }

        @objc func handlePan(_ recognizer: NSPanGestureRecognizer) {
            guard let scrollView else { return }
            let clipView = scrollView.contentView
            let translation = recognizer.translation(in: scrollView)
            recognizer.setTranslation(.zero, in: scrollView)
            let magnification = max(scrollView.magnification, 0.0001)
            var bounds = clipView.bounds
            bounds.origin.x -= translation.x / magnification
            bounds.origin.y -= translation.y / magnification
            clipView.setBoundsOrigin(clipView.constrainBoundsRect(bounds).origin)
            scrollView.reflectScrolledClipView(clipView)
        }

        /// Shows the current magnification on the zoom bar.
        private func reportZoom() {
            guard let scrollView else { return }
            let percent = Double(scrollView.magnification) * 100
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    if let state = self?.state, abs(state.percent - percent) > 0.01 { state.percent = percent }
                }
            }
        }

        func startObserving() {
            let center = NotificationCenter.default
            if let clipView = scrollView?.contentView {
                clipView.postsBoundsChangedNotifications = true
                observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification,
                                                    object: clipView, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reportZoom() }
                })
            }
            observers.append(center.addObserver(forName: .rosinaZoomFit, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.zoomToFit() }
            })
            observers.append(center.addObserver(forName: .rosinaZoomActual, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.zoomToActualSize() }
            })
            observers.append(center.addObserver(forName: .rosinaZoomIn, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.zoom(by: 1.5) }
            })
            observers.append(center.addObserver(forName: .rosinaZoomOut, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.zoom(by: 1 / 1.5) }
            })
            if let scrollView {
                scrollView.postsFrameChangedNotifications = true
                observers.append(center.addObserver(forName: NSView.frameDidChangeNotification,
                                                    object: scrollView, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.isFitted else { return }
                        self.zoomToFit()
                    }
                })
                observers.append(center.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification,
                                                    object: scrollView, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.isFitted = false }
                })
            }
        }

        func stopObserving() {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
        }
    }
}

/// Keeps the image centred when it is smaller than the visible area.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return rect }
        if rect.width > documentView.frame.width {
            rect.origin.x = (documentView.frame.width - rect.width) / 2
        }
        if rect.height > documentView.frame.height {
            rect.origin.y = (documentView.frame.height - rect.height) / 2
        }
        return rect
    }
}
