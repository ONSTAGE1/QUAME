import SwiftUI
import QuameCatalogue
import QuameLibrary

/// Right-hand panel: rating, colour label and metadata of the focused photograph.
struct InfoPanelView: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let photo = library.focusedPhoto {
                    content(for: photo)
                } else {
                    Text("Select a photograph to see its details.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.panel)
    }

    @ViewBuilder
    private func content(for photo: PhotoRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(photo.fileName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .textSelection(.enabled)
            if library.selection.count > 1 {
                Text("\(library.selection.count) photographs selected — ratings and labels apply to all")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.gold)
            }
        }

        if !FileManager.default.fileExists(atPath: photo.originalPath) {
            Label("Original file not found. It may have been moved, or its drive is disconnected.",
                  systemImage: "exclamationmark.triangle")
                .font(.system(size: 11))
                .foregroundStyle(Theme.warning)
        }

        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Rating")
            RatingControl(rating: photo.rating, starSize: 16) { library.setRating($0) }
        }

        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Colour Label")
            ColorLabelControl(label: photo.colorLabel) { library.setColorLabel($0) }
        }

        VStack(alignment: .leading, spacing: 7) {
            SectionHeading(title: "Capture")
            row("Camera", [photo.cameraMake, photo.cameraModel].compactMap { $0 }.uniquedCameraName())
            row("Lens", photo.lensModel)
            row("Exposure", exposureSummary(photo))
            row("Focal Length", photo.focalLength.map { "\(Self.trimmed($0)) mm" })
            row("Captured", photo.captureDate.map { Self.dateFormatter.string(from: $0) })
        }

        VStack(alignment: .leading, spacing: 7) {
            SectionHeading(title: "File")
            row("Format", ImageFileType(rawValue: photo.fileType)?.displayName ?? photo.fileType.uppercased())
            row("Dimensions", dimensions(photo))
            row("Size", ByteCountFormatter.string(fromByteCount: photo.fileSize, countStyle: .file))
            row("Imported", Self.dateFormatter.string(from: photo.importedAt))
            row("Folder", photo.folderPath)
            Button("Show in Finder") { library.revealInFinder(photo) }
                .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 84, alignment: .leading)
                Text(value)
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 11))
        }
    }

    private func dimensions(_ photo: PhotoRecord) -> String? {
        guard let width = photo.pixelWidth, let height = photo.pixelHeight else { return nil }
        let megapixels = Double(width * height) / 1_000_000
        return "\(width) × \(height) (\(String(format: "%.1f", megapixels)) MP)"
    }

    private func exposureSummary(_ photo: PhotoRecord) -> String? {
        var parts: [String] = []
        if let shutter = photo.shutterSpeed, shutter > 0 {
            parts.append(shutter >= 1 ? "\(Self.trimmed(shutter)) s" : "1/\(Int((1 / shutter).rounded())) s")
        }
        if let aperture = photo.aperture { parts.append("ƒ/\(Self.trimmed(aperture))") }
        if let iso = photo.iso { parts.append("ISO \(iso)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func trimmed(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

private extension Array where Element == String {
    /// Joins make and model without repeating the make ("Canon" + "Canon EOS R6m2").
    func uniquedCameraName() -> String? {
        guard let model = last else { return nil }
        guard count > 1, let make = first else { return model }
        return model.lowercased().hasPrefix(make.lowercased()) ? model : "\(make) \(model)"
    }
}
