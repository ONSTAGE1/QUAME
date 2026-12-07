import SwiftUI
import AppKit

/// A panel section with a clickable header that shows or hides its content.
/// Right-hand panels put the title on the right; left-hand panels on the left.
struct CollapsibleSection<Accessory: View, Content: View>: View {
    let title: String
    let edge: HorizontalEdge
    let accessory: () -> Accessory
    let content: () -> Content
    @State private var isExpanded: Bool

    init(_ title: String, edge: HorizontalEdge = .trailing, expanded: Bool = true,
         @ViewBuilder accessory: @escaping () -> Accessory,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.edge = edge
        self.accessory = accessory
        self.content = content
        _isExpanded = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    content()
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 12)
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if edge == .leading {
                triangle
                titleText
                Spacer(minLength: 4)
                if isExpanded { accessory() }
            } else {
                if isExpanded { accessory() }
                Spacer(minLength: 4)
                titleText
                triangle
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.system(size: 13))
            .foregroundStyle(Theme.textPrimary)
            .lineLimit(1)
    }

    private var triangle: some View {
        // Points down when open; towards the title when closed.
        Image(systemName: "triangle.fill")
            .font(.system(size: 7))
            .rotationEffect(.degrees(isExpanded ? 180 : (edge == .leading ? 90 : -90)))
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 10)
    }
}

extension CollapsibleSection where Accessory == EmptyView {
    init(_ title: String, edge: HorizontalEdge = .trailing, expanded: Bool = true,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title, edge: edge, expanded: expanded, accessory: { EmptyView() }, content: content)
    }
}

/// A side panel: scrolling sections with optional fixed buttons at the bottom.
struct SidePanel<Content: View, Footer: View>: View {
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) { content() }
            }
            footer()
        }
        .background(Theme.panel)
    }
}

extension SidePanel where Footer == EmptyView {
    init(@ViewBuilder content: @escaping () -> Content) {
        self.init(content: content, footer: { EmptyView() })
    }
}

/// The row of buttons at the foot of a side panel.
struct PanelFooter<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 8) { content() }
            .buttonStyle(RosinaButtonStyle(prominent: true))
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Theme.panel)
            .overlay(alignment: .top) { Rectangle().fill(Theme.divider).frame(height: 1) }
    }
}

/// An upward-pointing triangle, used as a slider handle.
struct TriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// A slim slider: a thin track (optionally a colour gradient that shows what
/// the slider does) with a small triangular handle beneath it.
struct TrackSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var fractionDigits = 0
    var track: [Color]?
    var onEditingChanged: (Bool) -> Void = { _ in }
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = 5
            let width = max(geometry.size.width - inset * 2, 1)
            let span = range.upperBound - range.lowerBound
            let fraction = span > 0 ? (value - range.lowerBound) / span : 0
            let x = inset + CGFloat(min(max(fraction, 0), 1)) * width
            ZStack(alignment: .topLeading) {
                Group {
                    if let track {
                        LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing)
                            .frame(height: 3)
                    } else {
                        Rectangle().fill(Theme.sliderTrack).frame(height: 2)
                    }
                }
                .frame(width: width)
                .offset(x: inset, y: 5)
                TriangleShape()
                    .fill(isDragging ? Theme.accent : Theme.sliderThumb)
                    .frame(width: 9, height: 7)
                    .offset(x: x - 4.5, y: 8)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        let position = Double(min(max((gesture.location.x - inset) / width, 0), 1))
                        let scale = pow(10, Double(fractionDigits))
                        value = ((range.lowerBound + position * span) * scale).rounded() / scale
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 16)
    }
}

/// A small fitted preview of the current photograph.
struct NavigatorView: View {
    let image: NSImage?

    var body: some View {
        ZStack {
            Theme.background
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(6)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 22, weight: .thin))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}
