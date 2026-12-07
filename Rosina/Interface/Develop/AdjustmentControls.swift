import SwiftUI
import RosinaDevelop

/// One adjustment on a single line: name, slider and value. Double-click the
/// name to reset it; type into the value to set it exactly.
struct AdjustmentSlider: View {
    let title: String
    let range: ClosedRange<Double>
    let defaultValue: Double
    let fractionDigits: Int
    @Binding var value: Double
    /// Called when a change is complete (slider released, value entered, reset).
    let onCommit: () -> Void
    /// Colours along the track, for sliders whose effect is a colour.
    var track: [Color]? = nil

    private var format: FloatingPointFormatStyle<Double> {
        FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(fractionDigits))
            .sign(strategy: range.lowerBound < 0 ? .always(includingZero: false) : .automatic)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(value == defaultValue ? Theme.textSecondary : Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 92, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    value = defaultValue
                    onCommit()
                }
                .help("Double-click to reset \(title)")
            TrackSlider(value: $value, range: range, fractionDigits: fractionDigits, track: track) { editing in
                if !editing { onCommit() }
            }
            TextField("", value: $value, format: format)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 44)
                .onSubmit(onCommit)
        }
        .frame(height: 20)
    }
}

/// The colour gradient shown on a slider's track, when its effect is a colour.
enum SliderTrack {
    private static func hue(_ degrees: Double, saturation: Double = 0.62, brightness: Double = 0.78) -> Color {
        var h = degrees.truncatingRemainder(dividingBy: 360)
        if h < 0 { h += 360 }
        return Color(hue: h / 360, saturation: saturation, brightness: brightness)
    }

    static func colors(for id: AdjustmentID) -> [Color]? {
        switch id {
        case .temperature:
            return [Color(red: 0.25, green: 0.43, blue: 0.80), Color(red: 0.72, green: 0.72, blue: 0.70),
                    Color(red: 0.86, green: 0.74, blue: 0.27)]
        case .tint:
            return [Color(red: 0.29, green: 0.66, blue: 0.32), Color(red: 0.72, green: 0.72, blue: 0.70),
                    Color(red: 0.76, green: 0.30, blue: 0.68)]
        case .saturation, .vibrance:
            return [Color(white: 0.55), hue(0, saturation: 0.7), hue(60, saturation: 0.7), hue(120, saturation: 0.7),
                    hue(200, saturation: 0.7), hue(280, saturation: 0.7)]
        default:
            break
        }
        for band in HSLBand.allCases {
            let centre = band.centerHue
            if id == .hsl(band, .hue) { return [hue(centre - 30), hue(centre), hue(centre + 30)] }
            if id == .hsl(band, .saturation) { return [Color(white: 0.55), hue(centre, saturation: 0.85)] }
            if id == .hsl(band, .luminance) {
                return [hue(centre, saturation: 0.7, brightness: 0.25), hue(centre, saturation: 0.45, brightness: 0.95)]
            }
        }
        for (primary, centre) in [(Primary.red, 0.0), (.green, 120.0), (.blue, 240.0)] {
            if id == .calibrationHue(primary) { return [hue(centre - 30), hue(centre), hue(centre + 30)] }
            if id == .calibrationSaturation(primary) { return [Color(white: 0.55), hue(centre, saturation: 0.85)] }
        }
        for zone in GradingZone.allCases where id == .gradingHue(zone) {
            return stride(from: 0.0, through: 360, by: 60).map { hue($0) }
        }
        return nil
    }
}

/// An `AdjustmentSlider` bound to a global adjustment of the current photograph.
struct DescriptorSlider: View {
    @EnvironmentObject private var develop: DevelopViewModel
    let descriptor: AdjustmentDescriptor

    var body: some View {
        AdjustmentSlider(title: descriptor.name, range: descriptor.range, defaultValue: descriptor.defaultValue,
                         fractionDigits: descriptor.fractionDigits, value: develop.binding(descriptor.id),
                         onCommit: { develop.commit(descriptor.name) },
                         track: SliderTrack.colors(for: descriptor.id))
    }
}

/// A collapsible group of adjustment controls in the right-hand panel, with
/// a reset for the whole group.
struct PanelSection<Content: View>: View {
    let title: String
    let expanded: Bool
    let resetIDs: [AdjustmentID]
    let content: () -> Content
    @EnvironmentObject private var develop: DevelopViewModel

    init(_ title: String, expanded: Bool = false, resetIDs: [AdjustmentID] = [],
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.expanded = expanded
        self.resetIDs = resetIDs
        self.content = content
    }

    var body: some View {
        CollapsibleSection(title, edge: .trailing, expanded: expanded, accessory: {
            if !resetIDs.isEmpty {
                Button("Reset") { develop.reset(resetIDs, label: "Reset \(title)") }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }
        }, content: content)
    }
}
