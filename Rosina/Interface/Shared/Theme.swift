import SwiftUI
import RosinaCatalogue

/// Rosina's visual identity: a neutral, low-contrast grey interface in the
/// tradition of professional photo editors, so colour judgements are made
/// against grey and nothing in the interface competes with the photograph.
enum Theme {
    private static func grey(_ value: Double) -> Color { Color(red: value, green: value, blue: value) }

    /// Module bar and filmstrip header: the darkest chrome.
    static let chrome = grey(0.098)
    /// Side panels.
    static let panel = grey(0.196)
    /// Fields, buttons and hovered rows inside panels.
    static let panelRaised = grey(0.255)
    /// The area behind photographs.
    static let background = grey(0.157)
    /// Grid and filmstrip cells.
    static let cell = grey(0.247)
    static let cellSelected = grey(0.365)
    static let cellFocused = grey(0.44)
    /// Thin separators between panels and sections.
    static let divider = grey(0.08)
    static let sliderTrack = grey(0.11)
    static let sliderThumb = grey(0.78)
    static let buttonFill = grey(0.32)
    static let buttonBorder = grey(0.12)

    static let textPrimary = grey(0.86)
    static let textSecondary = grey(0.67)
    static let textTertiary = grey(0.47)
    /// Highlight for the active item: near-white rather than a colour.
    static let accent = grey(0.95)
    /// Fill behind the active row or segment.
    static let selection = Color.white.opacity(0.09)
    static let warning = Color(red: 0.90, green: 0.58, blue: 0.32)

    static func color(for label: ColorLabel) -> Color {
        switch label {
        case .none: return Color.clear
        case .red: return Color(red: 0.78, green: 0.26, blue: 0.24)
        case .yellow: return Color(red: 0.84, green: 0.74, blue: 0.24)
        case .green: return Color(red: 0.33, green: 0.62, blue: 0.33)
        case .blue: return Color(red: 0.29, green: 0.47, blue: 0.80)
        case .purple: return Color(red: 0.55, green: 0.36, blue: 0.76)
        }
    }
}

/// Small heading used inside panels.
struct SectionHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A flat grey push button.
struct RosinaButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: prominent ? .medium : .regular))
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, prominent ? 16 : 10)
            .padding(.vertical, prominent ? 6 : 4)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(configuration.isPressed ? Theme.panelRaised : Theme.buttonFill)
            )
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.buttonBorder, lineWidth: 1))
    }
}
