import SwiftUI
import QuameDevelop

/// One adjustment: name, numeric field, reset button and slider.
struct AdjustmentSlider: View {
    let title: String
    let range: ClosedRange<Double>
    let defaultValue: Double
    let fractionDigits: Int
    @Binding var value: Double
    /// Called when a change is complete (slider released, value entered, reset).
    let onCommit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 4)
                TextField("", value: $value, format: .number.precision(.fractionLength(fractionDigits)))
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(value == defaultValue ? Theme.textSecondary : Theme.textPrimary)
                    .frame(width: 50)
                    .onSubmit(onCommit)
                Button {
                    value = defaultValue
                    onCommit()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.gold)
                }
                .buttonStyle(.plain)
                .opacity(value == defaultValue ? 0.2 : 1)
                .disabled(value == defaultValue)
                .help("Reset \(title)")
            }
            Slider(value: $value, in: range, onEditingChanged: { editing in
                if !editing { onCommit() }
            })
            .controlSize(.mini)
            .tint(Theme.gold)
        }
    }
}

/// An `AdjustmentSlider` bound to a global adjustment of the current photograph.
struct DescriptorSlider: View {
    @EnvironmentObject private var develop: DevelopViewModel
    let descriptor: AdjustmentDescriptor

    var body: some View {
        AdjustmentSlider(title: descriptor.name, range: descriptor.range, defaultValue: descriptor.defaultValue,
                         fractionDigits: descriptor.fractionDigits, value: develop.binding(descriptor.id),
                         onCommit: { develop.commit(descriptor.name) })
    }
}

/// A collapsible group of controls with an optional reset for the whole group.
struct PanelSection<Content: View>: View {
    let title: String
    var resetIDs: [AdjustmentID] = []
    let content: () -> Content
    @EnvironmentObject private var develop: DevelopViewModel
    @State private var isExpanded: Bool

    init(_ title: String, expanded: Bool = false, resetIDs: [AdjustmentID] = [],
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.resetIDs = resetIDs
        self.content = content
        _isExpanded = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 10)
                        Text(title.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(1.3)
                        Spacer()
                    }
                    .foregroundStyle(isExpanded ? Theme.gold : Theme.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if isExpanded && !resetIDs.isEmpty {
                    Button("Reset") { develop.reset(resetIDs, label: "Reset \(title)") }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 7) {
                    content()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.divider).frame(height: 1)
        }
    }
}
