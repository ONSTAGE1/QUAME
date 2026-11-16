import SwiftUI
import QuameCatalogue

/// QUAME's visual identity: charcoal surfaces, black panels, champagne-gold accents.
enum Theme {
    static let background = Color(red: 0.105, green: 0.105, blue: 0.115)
    static let panel = Color(red: 0.055, green: 0.055, blue: 0.06)
    static let panelRaised = Color(red: 0.14, green: 0.14, blue: 0.15)
    static let cell = Color(red: 0.16, green: 0.16, blue: 0.17)
    static let divider = Color.white.opacity(0.08)
    static let gold = Color(red: 0.84, green: 0.73, blue: 0.51)
    static let goldMuted = Color(red: 0.84, green: 0.73, blue: 0.51).opacity(0.18)
    static let textPrimary = Color(red: 0.93, green: 0.92, blue: 0.90)
    static let textSecondary = Color(red: 0.62, green: 0.61, blue: 0.59)
    static let textTertiary = Color(red: 0.42, green: 0.41, blue: 0.40)
    static let warning = Color(red: 0.90, green: 0.55, blue: 0.30)

    static func color(for label: ColorLabel) -> Color {
        switch label {
        case .none: return Color.clear
        case .red: return Color(red: 0.86, green: 0.27, blue: 0.25)
        case .yellow: return Color(red: 0.92, green: 0.78, blue: 0.25)
        case .green: return Color(red: 0.35, green: 0.72, blue: 0.40)
        case .blue: return Color(red: 0.30, green: 0.55, blue: 0.90)
        case .purple: return Color(red: 0.62, green: 0.42, blue: 0.85)
        }
    }
}

/// Small uppercase heading used at the top of panel sections.
struct SectionHeading: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.4)
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
