import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RosinaCatalogue
import RosinaDevelop
import RosinaRender

/// The four retouching workspaces share one layout and one editing engine:
/// they edit the same non-destructive settings as Develop.
enum RetouchKind {
    case portrait, hair, fabric, magic

    var title: String {
        switch self {
        case .portrait: return "Portrait AI"
        case .hair: return "Hair AI"
        case .fabric: return "Fabric AI"
        case .magic: return "Magic Studio"
        }
    }

    var descriptors: [RetouchDescriptor] {
        switch self {
        case .portrait: return Retouching.portrait
        case .hair: return Retouching.hair
        case .fabric: return Retouching.fabric
        case .magic: return Retouching.magic
        }
    }

    var brushes: [BrushLayer] {
        switch self {
        case .portrait: return []
        case .hair: return [.hairAssisted, .hairManual]
        case .fabric: return [.fabricArea]
        case .magic: return [.objectRemoval]
        }
    }

    /// The area the automatic tools act on, shown as an overlay on request.
    var overlay: RetouchOverlay {
        switch self {
        case .portrait: return .skin
        case .hair: return .hairBand
        case .fabric: return .clothing
        case .magic: return .subject
        }
    }

    var overlayTitle: String {
        switch self {
        case .portrait: return "Show Detected Skin"
        case .hair: return "Show Detected Flyaways"
        case .fabric: return "Show Detected Clothing"
        case .magic: return "Show Detected Subject"
        }
    }

    var notes: [String] {
        switch self {
        case .portrait:
            return ["Works on every face found in the photograph.",
                    "Faces and skin are detected on this Mac. Facial structure is never reshaped."]
        case .hair:
            return [Retouching.automaticFlyawayRemovalEnabled
                    ? "Flyaway removal finds single stray hairs that cross the background outside the outline of the head, removes them and rebuilds the background behind them. Curls, braids, locs, afros and edges inside the hairstyle are left alone. Raise the strength to catch fainter strands."
                    : "Automatic flyaway removal is switched off while it is being rebuilt. Use the manual brush to remove stray hairs.",
                    "Assisted brush: removes thin strands under the brush and rebuilds what is behind them. Manual brush: replaces everything under the brush with reconstructed background."]
        case .fabric:
            return ["Flattens creases; it does not move, straighten or reshape clothing, and never changes body shape.",
                    "Paint with the area brush to correct only chosen garments. Without painted areas, detected clothing is used."]
        case .magic:
            return ["Object removal fills from the surroundings: good for spots, wires and small distractions on simple backgrounds. It does not invent new detail.",
                    "Transparent backgrounds need PNG or TIFF export."]
        }
    }
}

struct RetouchWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    let kind: RetouchKind

    var body: some View {
        Group {
            if library.photos.isEmpty {
                VStack(spacing: 10) {
                    Text(kind.title)
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Import photographs in the Library first.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
            } else {
                VStack(spacing: 0) {
                    HSplitView {
                        centre
                            .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                        if appState.showRightPanel {
                            RetouchPanel(kind: kind)
                                .frame(minWidth: 290, idealWidth: 330, maxWidth: 440)
                        }
                    }
                    if appState.showFilmstrip {
                        FilmstripView()
                            .frame(height: FilmstripView.height)
                    }
                }
            }
        }
        .task(id: library.focusedID) {
            if library.focusedID == nil, let first = library.photos.first { library.select(first) }
            develop.load(library.focusedPhoto, catalogue: library.catalogue)
        }
        .onDisappear {
            develop.activeBrush = nil
            develop.retouchOverlay = nil
            develop.isComparing = false
        }
    }

    private var centre: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(develop.photo?.fileName ?? "")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Toggle(isOn: $develop.isComparing) {
                    Label("Compare", systemImage: "rectangle.split.2x1")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .disabled(develop.activeBrush != nil)
                .help("Before and after with a draggable divider")
                Toggle(isOn: $develop.showBefore) {
                    Label("Before", systemImage: "rectangle.lefthalf.inset.filled")
                }
                .toggleStyle(.button)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Theme.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 1) }
            Rectangle().fill(Theme.divider).frame(height: 1)

            ZStack {
                Theme.background
                if let image = develop.previewImage {
                    if let brush = develop.activeBrush {
                        BrushCanvasView(image: image) { develop.addStroke($0, to: brush) }
                    } else if develop.isComparing, let before = develop.beforeImage {
                        CompareSliderView(before: before, after: image)
                    } else {
                        ZoomableImageView(image: image)
                    }
                } else if develop.loadFailed {
                    Text("This photograph could not be opened.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.background)
    }
}

private struct RetouchPanel: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    let kind: RetouchKind
    @State private var batchMessage: String?

    var body: some View {
        ScrollView {
            CollapsibleSection("Histogram") {
                HistogramView(image: develop.previewImage, photo: develop.photo)
            }
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        SectionHeading(title: kind.title)
                        Button("Reset") {
                            develop.update("Reset \(kind.title)") { settings in
                                for descriptor in kind.descriptors { settings.retouch[descriptor.id] = descriptor.defaultValue }
                                for layer in kind.brushes { settings.retouch[layer] = [] }
                                if kind == .magic { settings.retouch.background = BackgroundStyle() }
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                    }
                    ForEach(kind.descriptors) { descriptor in
                        AdjustmentSlider(title: descriptor.name, range: descriptor.range,
                                         defaultValue: descriptor.defaultValue, fractionDigits: 0,
                                         value: develop.retouchBinding(descriptor.id),
                                         onCommit: { develop.commit(descriptor.name) })
                            .help(descriptor.help)
                    }
                    if kind != .hair || Retouching.automaticFlyawayRemovalEnabled {
                        Toggle(kind.overlayTitle, isOn: Binding(
                            get: { develop.retouchOverlay == kind.overlay },
                            set: { develop.retouchOverlay = $0 ? kind.overlay : nil }))
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .font(.system(size: 11))
                    }
                }

                if !kind.brushes.isEmpty { brushes }
                if kind == .magic { BackgroundControls() }
                batch

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(kind.notes, id: \.self) { note in
                        Text(note)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
        }
        .background(Theme.panel)
    }

    private var brushes: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Brushes")
            ForEach(kind.brushes, id: \.self) { layer in
                HStack(spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { develop.activeBrush == layer },
                        set: { develop.activeBrush = $0 ? layer : nil })) {
                        Label(layer.displayName, systemImage: "paintbrush.pointed")
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    Spacer()
                    let count = develop.settings.retouch[layer].count
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                        Button("Clear") { develop.clearStrokes(layer) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            AdjustmentSlider(title: "Brush Size", range: 0.3...8, defaultValue: 1.5, fractionDigits: 1,
                             value: Binding(get: { develop.brushRadius * 100 }, set: { develop.brushRadius = $0 / 100 }),
                             onCommit: {})
            if develop.activeBrush != nil {
                Text("Painting: the whole photograph is shown uncropped. Each stroke can be undone with ⌘Z.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var batch: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Batch")
            let others = library.selectedPhotos.filter { $0.id != develop.photo?.id }
            Button("Apply These Settings to \(others.count) Other Selected") {
                let source = develop.settings.retouch
                let descriptors = kind.descriptors
                let copyBackground = kind == .magic
                let changed = develop.applyToPhotos(others, label: "Batch \(kind.title)") { settings in
                    for descriptor in descriptors { settings.retouch[descriptor.id] = source[descriptor.id] }
                    if copyBackground { settings.retouch.background = source.background }
                }
                batchMessage = "Applied to \(changed) photograph\(changed == 1 ? "" : "s"). Brush strokes are not copied."
            }
            .controlSize(.small)
            .disabled(others.isEmpty)
            Text(batchMessage ?? "Select several photographs in the filmstrip (⌘-click or ⇧-click) to retouch them together.")
                .font(.system(size: 10))
                .foregroundStyle(batchMessage == nil ? Theme.textTertiary : Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct BackgroundControls: View {
    @EnvironmentObject private var develop: DevelopViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Background")
            Picker("", selection: Binding(
                get: { develop.settings.retouch.background.kind },
                set: { kind in develop.update("Background: \(kind.displayName)") { $0.retouch.background.kind = kind } })) {
                ForEach(BackgroundKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)

            let style = develop.settings.retouch.background
            if style.kind == .color {
                ColorPicker("Colour", selection: Binding(
                    get: { Color(red: style.red, green: style.green, blue: style.blue) },
                    set: { color in
                        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                        develop.update("Background Colour") {
                            $0.retouch.background.red = Double(rgb.redComponent)
                            $0.retouch.background.green = Double(rgb.greenComponent)
                            $0.retouch.background.blue = Double(rgb.blueComponent)
                        }
                    }), supportsOpacity: false)
                    .font(.system(size: 11))
            }
            if style.kind == .image {
                HStack {
                    Text(style.imagePath.isEmpty ? "No image chosen" : URL(fileURLWithPath: style.imagePath).lastPathComponent)
                        .font(.system(size: 11))
                        .foregroundStyle(style.imagePath.isEmpty ? Theme.warning : Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.canChooseDirectories = false
                        panel.allowedContentTypes = [.image]
                        if panel.runModal() == .OK, let url = panel.url {
                            develop.update("Background Image") { $0.retouch.background.imagePath = url.path }
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}
