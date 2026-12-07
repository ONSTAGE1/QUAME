import SwiftUI
import RosinaCatalogue
import RosinaLibrary

/// Right-hand panel: histogram, then the focused photograph's rating,
/// label and metadata, with Export at the foot.
struct InfoPanelView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        SidePanel {
            CollapsibleSection("Histogram") {
                HistogramView(image: library.focusedPhoto.flatMap { library.thumbnails.cachedThumbnail(forPhotoID: $0.id) },
                              photo: library.focusedPhoto)
            }
            if let photo = library.focusedPhoto {
                CollapsibleSection("Quick Develop") {
                    row("Rating") {
                        RatingControl(rating: photo.rating, starSize: 13) { library.setRating($0) }
                    }
                    row("Label") {
                        ColorLabelControl(label: photo.colorLabel) { library.setColorLabel($0) }
                    }
                    if library.selection.count > 1 {
                        Text("\(library.selection.count) photographs selected — rating and label apply to all")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                CollapsibleSection("Keywording") {
                    KeywordingView(photo: photo)
                }
                CollapsibleSection("Keyword List", expanded: false) {
                    if library.keywordCounts.isEmpty {
                        Text("No keywords yet.").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    }
                    ForEach(library.keywordCounts, id: \.name) { keyword in
                        HStack {
                            Text(keyword.name)
                            Spacer()
                            Text("\(keyword.count)").foregroundStyle(Theme.textTertiary)
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(library.source == .keyword(keyword.name) ? Theme.accent : Theme.textPrimary)
                        .contentShape(Rectangle())
                        .onTapGesture { library.show(.keyword(keyword.name)) }
                        .help("Show photographs with this keyword")
                    }
                }
                CollapsibleSection("Title & Caption", expanded: false) {
                    TitleCaptionEditor(photo: photo).id(photo.id)
                }
                CollapsibleSection("Metadata") {
                    if !FileManager.default.fileExists(atPath: photo.originalPath) {
                        Label("Original file not found. It may have been moved, or its drive is disconnected.",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.warning)
                    }
                    row("File Name", photo.fileName)
                    row("Folder", URL(fileURLWithPath: photo.folderPath).lastPathComponent)
                    row("Format", ImageFileType(rawValue: photo.fileType)?.displayName ?? photo.fileType.uppercased())
                    row("Dimensions", dimensions(photo))
                    row("File Size", ByteCountFormatter.string(fromByteCount: photo.fileSize, countStyle: .file))
                    row("Captured", photo.captureDate.map { Self.dateFormatter.string(from: $0) })
                    row("Camera", [photo.cameraMake, photo.cameraModel].compactMap { $0 }.uniquedCameraName())
                    row("Lens", photo.lensModel)
                    row("Exposure", exposureSummary(photo))
                    row("Focal Length", photo.focalLength.map { "\(Self.trimmed($0)) mm" })
                    row("Imported", Self.dateFormatter.string(from: photo.importedAt))
                    Button("Show in Finder") { library.revealInFinder(photo) }
                        .buttonStyle(RosinaButtonStyle())
                        .padding(.top, 4)
                }
            } else {
                Text("Select a photograph to see its details.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(14)
            }
        } footer: {
            PanelFooter {
                Button("Export…") { appState.workspace = .export }
                    .disabled(library.selection.isEmpty)
            }
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 76, alignment: .trailing)
            content()
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 76, alignment: .trailing)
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

/// The focused photograph's keywords, with a field to add more to the selection.
private struct KeywordingView: View {
    @EnvironmentObject private var library: LibraryViewModel
    let photo: PhotoRecord
    @State private var entry = ""

    var body: some View {
        let keywords = library.keywords(for: photo)
        VStack(alignment: .leading, spacing: 6) {
            if keywords.isEmpty {
                Text("No keywords.").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            }
            FlowRow(items: keywords) { keyword in
                HStack(spacing: 3) {
                    Text(keyword)
                    Button {
                        library.removeKeyword(keyword)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .help("Remove from the selected photographs")
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 3).fill(Theme.panelRaised))
            }
            TextField("Add keywords, separated by commas", text: $entry)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit {
                    library.addKeywords(entry)
                    entry = ""
                }
            if library.selection.count > 1 {
                Text("Keywords are added to all \(library.selection.count) selected photographs.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

/// Wraps small views onto as many lines as they need.
private struct FlowRow<Item: Hashable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 260
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Title and caption of the focused photograph, saved when editing ends.
private struct TitleCaptionEditor: View {
    @EnvironmentObject private var library: LibraryViewModel
    let photo: PhotoRecord
    @State private var title = ""
    @State private var caption = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            TextField("Caption", text: $caption, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...5)
            Button("Save") { save() }
                .buttonStyle(RosinaButtonStyle())
                .disabled(title == (photo.title ?? "") && caption == (photo.caption ?? ""))
        }
        .controlSize(.small)
        .onAppear {
            title = photo.title ?? ""
            caption = photo.caption ?? ""
        }
    }

    private func save() { library.setTitle(title, caption: caption, for: photo) }
}
