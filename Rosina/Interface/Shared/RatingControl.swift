import SwiftUI
import RosinaCatalogue

/// Five clickable stars. Clicking the current rating clears it.
struct RatingControl: View {
    let rating: Int
    var starSize: CGFloat = 14
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { value in
                Button {
                    onChange(value == rating ? 0 : value)
                } label: {
                    Image(systemName: value <= rating ? "star.fill" : "star")
                        .font(.system(size: starSize))
                        .foregroundStyle(value <= rating ? Theme.textPrimary : Theme.textTertiary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("\(value) star\(value == 1 ? "" : "s")")
            }
        }
    }
}

/// Read-only star row used in grid cells.
struct RatingBadge: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<max(rating, 0), id: \.self) { _ in
                Image(systemName: "star.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

/// A row of colour swatches. The first swatch clears the label.
struct ColorLabelControl: View {
    let label: ColorLabel
    let onChange: (ColorLabel) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ColorLabel.allCases, id: \.self) { candidate in
                Button {
                    onChange(candidate)
                } label: {
                    ZStack {
                        if candidate == .none {
                            Circle().strokeBorder(Theme.textTertiary, lineWidth: 1)
                            Image(systemName: "xmark")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(Theme.textTertiary)
                        } else {
                            Circle().fill(Theme.color(for: candidate))
                        }
                        if candidate == label {
                            Circle().strokeBorder(Theme.textPrimary, lineWidth: 2).padding(-3)
                        }
                    }
                    .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help(candidate.displayName)
            }
        }
    }
}
