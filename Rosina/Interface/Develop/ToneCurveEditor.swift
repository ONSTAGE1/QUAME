import SwiftUI
import RosinaDevelop

/// Interactive tone curve. Drag to add or move a point; drag a point well
/// outside the graph to remove it.
struct ToneCurveEditor: View {
    @EnvironmentObject private var develop: DevelopViewModel
    @State private var channel: CurveChannel = .master
    @State private var dragIndex: Int?
    @State private var removedPoint = false

    private var points: [CurvePoint] { develop.settings.curves[channel] }

    private var strokeColor: Color {
        switch channel {
        case .master: return Theme.textPrimary
        case .red: return Theme.color(for: .red)
        case .green: return Theme.color(for: .green)
        case .blue: return Theme.color(for: .blue)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $channel) {
                Text("RGB").tag(CurveChannel.master)
                Text("Red").tag(CurveChannel.red)
                Text("Green").tag(CurveChannel.green)
                Text("Blue").tag(CurveChannel.blue)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)

            GeometryReader { geometry in
                let size = geometry.size
                Canvas { context, canvasSize in
                    var grid = Path()
                    for step in 1..<4 {
                        let fraction = CGFloat(step) / 4
                        grid.move(to: CGPoint(x: fraction * canvasSize.width, y: 0))
                        grid.addLine(to: CGPoint(x: fraction * canvasSize.width, y: canvasSize.height))
                        grid.move(to: CGPoint(x: 0, y: fraction * canvasSize.height))
                        grid.addLine(to: CGPoint(x: canvasSize.width, y: fraction * canvasSize.height))
                    }
                    context.stroke(grid, with: .color(Theme.divider), lineWidth: 1)

                    let table = ToneCurve(points: points).table
                    var curve = Path()
                    for (index, value) in table.enumerated() {
                        let point = CGPoint(x: CGFloat(index) / CGFloat(table.count - 1) * canvasSize.width,
                                            y: (1 - CGFloat(value)) * canvasSize.height)
                        if index == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
                    }
                    context.stroke(curve, with: .color(strokeColor), lineWidth: 1.5)

                    for point in points {
                        let centre = CGPoint(x: point.x * canvasSize.width, y: (1 - point.y) * canvasSize.height)
                        let dot = Path(ellipseIn: CGRect(x: centre.x - 4, y: centre.y - 4, width: 8, height: 8))
                        context.fill(dot, with: .color(Theme.accent))
                    }
                }
                .background(Theme.panelRaised)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in drag(to: value.location, in: size) }
                        .onEnded { _ in
                            dragIndex = nil
                            removedPoint = false
                            develop.commit("Tone Curve")
                        }
                )
            }
            .frame(height: 170)

            HStack {
                Text("Drag to add or move a point. Drag a point off the graph to remove it.")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Button("Reset") {
                    develop.update("Reset Tone Curve") { $0.curves[channel] = [] }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(Theme.accent)
                .disabled(points.isEmpty)
            }
        }
    }

    private func drag(to location: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0, !removedPoint else { return }
        let rawX = Double(location.x / size.width)
        let rawY = Double(1 - location.y / size.height)
        var current = points

        if dragIndex == nil {
            // Grab the nearest existing point, or create a new one.
            let nearest = current.indices.min { a, b in
                hypot(current[a].x - rawX, current[a].y - rawY) < hypot(current[b].x - rawX, current[b].y - rawY)
            }
            if let nearest, hypot(current[nearest].x - rawX, current[nearest].y - rawY) < 0.07 {
                dragIndex = nearest
            } else {
                let point = CurvePoint(x: min(max(rawX, 0), 1), y: min(max(rawY, 0), 1))
                let insertAt = current.firstIndex { $0.x > point.x } ?? current.count
                current.insert(point, at: insertAt)
                dragIndex = insertAt
            }
        }
        guard let index = dragIndex, current.indices.contains(index) else { return }

        if rawY < -0.25 || rawY > 1.25 || rawX < -0.25 || rawX > 1.25 {
            current.remove(at: index)
            dragIndex = nil
            removedPoint = true
        } else {
            // A point cannot cross its neighbours.
            let lower = index > 0 ? current[index - 1].x + 0.01 : 0
            let upper = index < current.count - 1 ? current[index + 1].x - 0.01 : 1
            current[index] = CurvePoint(x: min(max(rawX, lower), max(lower, upper)), y: min(max(rawY, 0), 1))
        }
        develop.settings.curves[channel] = current
        develop.scheduleRender()
    }
}
