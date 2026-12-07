import SwiftUI
import AppKit
import MapKit
import RosinaCatalogue
import RosinaOutput

/// Shared footer for output panels: progress and the last message.
private struct OutputStatus: View {
    @EnvironmentObject private var output: OutputViewModel

    var body: some View {
        if let busy = output.busy {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(busy).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            }
        } else if let message = output.message {
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

private func settingRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    HStack(spacing: 8) {
        Text(title)
            .font(.system(size: 11))
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 84, alignment: .leading)
        content()
        Spacer(minLength: 0)
    }
    .controlSize(.small)
}

private struct PhotoCountNote: View {
    let count: Int
    let selectedCount: Int

    var body: some View {
        Text(selectedCount >= 2 ? "Using the \(count) selected photographs." :
                "Using all \(count) photographs in view. Select two or more to use just those.")
            .font(.system(size: 10))
            .foregroundStyle(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Map

struct MapWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @State private var position: MapCameraPosition = .automatic
    @State private var placing = false
    @State private var satellite = false

    var body: some View {
        let located = library.photos.filter(\.hasLocation)
        HSplitView {
            if appState.showLeftPanel {
                SidePanel {
                    CollapsibleSection("Map", edge: .leading) {
                        Text("\(located.count) of \(library.photos.count) photographs in view have a location.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                        Toggle("Satellite", isOn: $satellite).toggleStyle(.checkbox).controlSize(.small)
                        Button(placing ? "Click the Map to Place…" : "Place \(library.selection.count) Selected Here…") {
                            placing.toggle()
                        }
                        .buttonStyle(RosinaButtonStyle())
                        .disabled(library.selection.isEmpty)
                        Button("Remove Location from Selected") { library.setLocation(nil) }
                            .buttonStyle(RosinaButtonStyle())
                            .disabled(library.selectedPhotos.allSatisfy { !$0.hasLocation })
                        Text("Locations are read from the camera's GPS when photographs are imported. Click a photograph on the map to select it.")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minWidth: 220, idealWidth: 250, maxWidth: 340)
            }
            MapReader { proxy in
                Map(position: $position) {
                    ForEach(located) { photo in
                        Annotation(photo.displayName, coordinate: CLLocationCoordinate2D(latitude: photo.latitude ?? 0,
                                                                                         longitude: photo.longitude ?? 0)) {
                            ThumbnailImage(photo: photo, store: library.thumbnails)
                                .frame(width: 46, height: 46)
                                .background(Theme.cell)
                                .overlay(Rectangle().strokeBorder(library.selection.contains(photo.id) ? Color.white : Color.black.opacity(0.6),
                                                                  lineWidth: library.selection.contains(photo.id) ? 2 : 1))
                                .onTapGesture { library.select(photo) }
                        }
                    }
                }
                .mapStyle(satellite ? .hybrid : .standard)
                .onTapGesture { location in
                    guard placing, let coordinate = proxy.convert(location, from: .local) else { return }
                    library.setLocation((coordinate.latitude, coordinate.longitude))
                    placing = false
                }
                .overlay(alignment: .top) {
                    if placing {
                        Text("Click where the selected photographs were taken")
                            .font(.system(size: 12))
                            .padding(8)
                            .background(Capsule().fill(Theme.panel.opacity(0.9)))
                            .padding(10)
                    }
                }
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Slideshow

struct SlideshowWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var output: OutputViewModel
    @AppStorage("rosina.slideshow.seconds") private var seconds = 4.0
    @AppStorage("rosina.slideshow.fade") private var fade = 1.0
    @AppStorage("rosina.slideshow.shuffle") private var shuffle = false
    @AppStorage("rosina.slideshow.loop") private var loop = true
    @AppStorage("rosina.slideshow.captions") private var captions = true
    @State private var playing: Date?

    private var settings: SlideshowSettings {
        var s = SlideshowSettings()
        s.slideSeconds = seconds
        s.fadeSeconds = fade
        s.shuffle = shuffle
        s.loop = loop
        s.showCaptions = captions
        return s
    }

    var body: some View {
        let photos = output.photos(from: library)
        HSplitView {
            if appState.showLeftPanel && playing == nil {
                SidePanel {
                    CollapsibleSection("Playback", edge: .leading) {
                        settingRow("Slide") {
                            Slider(value: $seconds, in: 1...15, step: 0.5)
                            Text(String(format: "%.1f s", seconds)).monospacedDigit().font(.system(size: 11))
                        }
                        settingRow("Fade") {
                            Slider(value: $fade, in: 0...3, step: 0.25)
                            Text(String(format: "%.2f s", fade)).monospacedDigit().font(.system(size: 11))
                        }
                        Toggle("Shuffle", isOn: $shuffle).toggleStyle(.checkbox)
                        Toggle("Repeat", isOn: $loop).toggleStyle(.checkbox)
                        Toggle("Show titles and captions", isOn: $captions).toggleStyle(.checkbox)
                        PhotoCountNote(count: photos.count, selectedCount: library.selection.count)
                    }
                } footer: {
                    PanelFooter {
                        Button("Play") { playing = Date() }
                            .disabled(photos.isEmpty)
                    }
                }
                .frame(minWidth: 220, idealWidth: 250, maxWidth: 340)
            }
            ZStack {
                Color.black
                if let start = playing {
                    SlideshowPlayer(photos: photos, settings: settings, start: start, seed: UInt64(start.timeIntervalSince1970)) {
                        playing = nil
                    }
                } else if let first = photos.first {
                    ThumbnailImage(photo: first, store: library.thumbnails).padding(40)
                    Text("Press Play. Esc or a click stops the slideshow.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(16)
                }
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Plays the slides with cross-fades. Images are rendered with their edits
/// at screen size, a few slides ahead.
private struct SlideshowPlayer: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var output: OutputViewModel
    let photos: [PhotoRecord]
    let settings: SlideshowSettings
    let start: Date
    let seed: UInt64
    let onStop: () -> Void
    @State private var images: [Int64: NSImage] = [:]
    @State private var order: [Int] = []

    var body: some View {
        TimelineView(.animation) { context in
            let position = settings.position(at: context.date.timeIntervalSince(start), count: order.count)
            ZStack {
                if let position {
                    slide(order[position.slide]).opacity(1 - position.fade)
                    if position.fade > 0 { slide(order[position.next]).opacity(position.fade) }
                } else {
                    Text("The End").font(.system(size: 18, weight: .light)).foregroundStyle(Theme.textSecondary)
                }
            }
            .task(id: position?.slide) {
                guard let position else { return }
                for offset in 0..<3 {
                    let index = order[(position.slide + offset) % order.count]
                    let photo = photos[index]
                    if images[photo.id] == nil {
                        images[photo.id] = await output.rendered(photo, catalogue: library.catalogue, engine: develop.engine, maxDimension: 2560)
                    }
                }
                // Keep memory bounded.
                let keep = Set((0..<4).map { photos[order[(position.slide + $0) % order.count]].id })
                images = images.filter { keep.contains($0.key) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onStop)
        .onExitCommand(perform: onStop)
        .onAppear { order = settings.order(count: photos.count, seed: seed) }
    }

    @ViewBuilder
    private func slide(_ index: Int) -> some View {
        let photo = photos[index]
        ZStack(alignment: .bottom) {
            if let image = images[photo.id] {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                ThumbnailImage(photo: photo, store: library.thumbnails)
            }
            if settings.showCaptions, let text = [photo.title, photo.caption].compactMap({ $0 }).first {
                Text(text)
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.bottom, 24)
            }
        }
        .padding(24)
    }
}

// MARK: - Print

struct PrintWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var output: OutputViewModel
    @State private var layout = PrintLayout()
    @State private var pageIndex = 0

    var body: some View {
        let photos = output.photos(from: library)
        let pages = layout.pages(photoCount: photos.count)
        HSplitView {
            if appState.showLeftPanel {
                SidePanel {
                    CollapsibleSection("Layout", edge: .leading) {
                        settingRow("Paper") {
                            Picker("", selection: $layout.paper) {
                                ForEach(PaperSize.printSizes) { Text($0.name).tag($0) }
                            }
                            .labelsHidden()
                        }
                        Toggle("Landscape", isOn: $layout.landscape).toggleStyle(.checkbox).controlSize(.small)
                        settingRow("Rows") { Stepper("\(layout.rows)", value: $layout.rows, in: 1...8) }
                        settingRow("Columns") { Stepper("\(layout.columns)", value: $layout.columns, in: 1...8) }
                        settingRow("Margins") {
                            Slider(value: $layout.margin, in: 0...108, step: 9)
                            Text("\(Int(layout.margin / 72 * 25.4)) mm").font(.system(size: 11)).monospacedDigit()
                        }
                        settingRow("Spacing") {
                            Slider(value: $layout.spacing, in: 0...72, step: 3)
                        }
                        Picker("", selection: $layout.fit) {
                            Text("Fit whole photo").tag(FitMode.fit)
                            Text("Fill cell (crop)").tag(FitMode.fill)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        Toggle("Show captions", isOn: $layout.showCaptions).toggleStyle(.checkbox).controlSize(.small)
                        Toggle("Repeat each photo on its own page", isOn: $layout.repeatOnePerPage).toggleStyle(.checkbox).controlSize(.small)
                        PhotoCountNote(count: photos.count, selectedCount: library.selection.count)
                        OutputStatus()
                    }
                } footer: {
                    PanelFooter {
                        Button("Save PDF…") {
                            output.print(layout: layout, photos: output.outputPhotos(photos, catalogue: library.catalogue),
                                         engine: develop.engine, saveOnly: true)
                        }
                        Button("Print…") {
                            output.print(layout: layout, photos: output.outputPhotos(photos, catalogue: library.catalogue),
                                         engine: develop.engine, saveOnly: false)
                        }
                    }
                    .disabled(photos.isEmpty || output.busy != nil)
                }
                .frame(minWidth: 240, idealWidth: 270, maxWidth: 360)
            }
            VStack(spacing: 8) {
                PagePreview(page: layout.page) { scale in
                    let cells = layout.cells()
                    let indexes = pages.indices.contains(pageIndex) ? pages[pageIndex] : []
                    ForEach(Array(indexes.enumerated()), id: \.offset) { slot, index in
                        if slot < cells.count, index < photos.count {
                            PreviewCell(photo: photos[index], box: cells[slot], scale: scale, fill: layout.fit == .fill)
                        }
                    }
                }
                PageStepper(index: $pageIndex, count: pages.count)
            }
            .padding(20)
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
        .onChange(of: pages.count) { _, count in pageIndex = min(pageIndex, max(count - 1, 0)) }
    }
}

/// A white page drawn at the largest size that fits, with content in page points.
private struct PagePreview<Content: View>: View {
    let page: PaperSize
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / page.width, geometry.size.height / page.height)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.white)
                content(scale)
            }
            .frame(width: page.width * scale, height: page.height * scale)
            .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct PreviewCell: View {
    @EnvironmentObject private var library: LibraryViewModel
    let photo: PhotoRecord
    let box: Box
    let scale: Double
    let fill: Bool

    var body: some View {
        ThumbnailImage(photo: photo, store: library.thumbnails)
            .aspectRatio(contentMode: fill ? .fill : .fit)
            .frame(width: box.width * scale, height: box.height * scale)
            .clipped()
            .offset(x: box.x * scale, y: box.y * scale)
    }
}

private struct PageStepper: View {
    @Binding var index: Int
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            Button { index = max(index - 1, 0) } label: { Image(systemName: "chevron.left") }
                .disabled(index == 0)
            Text(count == 0 ? "No pages" : "Page \(index + 1) of \(count)")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
            Button { index = min(index + 1, count - 1) } label: { Image(systemName: "chevron.right") }
                .disabled(index >= count - 1)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.textSecondary)
    }
}

// MARK: - Book

struct BookWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var output: OutputViewModel
    @State private var settings = BookSettings()
    @State private var templates: [BookTemplate] = [.fullBleed, .twoAcross, .single, .fourGrid]
    @State private var pages: [BookPage] = []
    @State private var pageIndex = 0

    var body: some View {
        let photos = output.photos(from: library)
        HSplitView {
            if appState.showLeftPanel {
                SidePanel {
                    CollapsibleSection("Book", edge: .leading) {
                        TextField("Title (optional title page)", text: $settings.title)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                        settingRow("Size") {
                            Picker("", selection: $settings.size) {
                                ForEach(PaperSize.bookSizes) { Text($0.name).tag($0) }
                            }
                            .labelsHidden()
                        }
                        settingRow("Margins") { Slider(value: $settings.margin, in: 0...72, step: 6) }
                        settingRow("Gap") { Slider(value: $settings.gap, in: 0...36, step: 3) }
                        Picker("", selection: $settings.fit) {
                            Text("Fit").tag(FitMode.fit)
                            Text("Fill").tag(FitMode.fill)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                    }
                    CollapsibleSection("Auto Layout", edge: .leading) {
                        ForEach(BookTemplate.allCases, id: \.self) { template in
                            Toggle(template.displayName, isOn: Binding(
                                get: { templates.contains(template) },
                                set: { on in
                                    if on { templates.append(template) } else { templates.removeAll { $0 == template } }
                                }))
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                        }
                        Button("Lay Out \(photos.count) Photographs") {
                            pages = BookSettings.autoLayout(photoCount: photos.count, templates: templates)
                            pageIndex = 0
                        }
                        .buttonStyle(RosinaButtonStyle())
                        .disabled(photos.isEmpty)
                        PhotoCountNote(count: photos.count, selectedCount: library.selection.count)
                        OutputStatus()
                    }
                } footer: {
                    PanelFooter {
                        Button("Save Book PDF…") {
                            output.saveBook(settings: settings, pages: pages,
                                            photos: output.outputPhotos(photos, catalogue: library.catalogue), engine: develop.engine)
                        }
                        .disabled(pages.isEmpty || output.busy != nil)
                    }
                }
                .frame(minWidth: 240, idealWidth: 270, maxWidth: 360)
            }
            VStack(spacing: 8) {
                if pages.isEmpty {
                    Text("Choose page designs and press Lay Out.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let page = pages[min(pageIndex, pages.count - 1)]
                    PagePreview(page: settings.size) { scale in
                        let slots = page.template.slots(page: settings.size, margin: settings.margin, gap: settings.gap)
                        ForEach(Array(page.photos.enumerated()), id: \.offset) { slot, index in
                            if slot < slots.photos.count, index < photos.count {
                                PreviewCell(photo: photos[index], box: slots.photos[slot], scale: scale,
                                            fill: page.template == .fullBleed || settings.fit == .fill)
                            }
                        }
                    }
                    HStack {
                        PageStepper(index: $pageIndex, count: pages.count)
                        Picker("Design", selection: Binding(
                            get: { pages[min(pageIndex, pages.count - 1)].template },
                            set: { pages[min(pageIndex, pages.count - 1)].template = $0 })) {
                            ForEach(BookTemplate.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        .fixedSize()
                        .controlSize(.small)
                        .help("Changing a page's design keeps its photographs; extra slots stay empty")
                    }
                }
            }
            .padding(20)
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
    }
}

// MARK: - Web

struct WebWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var output: OutputViewModel
    @State private var settings = WebGallerySettings()

    var body: some View {
        let photos = output.photos(from: library)
        HSplitView {
            if appState.showLeftPanel {
                SidePanel {
                    CollapsibleSection("Gallery", edge: .leading) {
                        TextField("Title", text: $settings.title).textFieldStyle(.roundedBorder).controlSize(.small)
                        TextField("Subtitle", text: $settings.subtitle).textFieldStyle(.roundedBorder).controlSize(.small)
                        Toggle("Dark background", isOn: $settings.darkBackground).toggleStyle(.checkbox).controlSize(.small)
                        Toggle("Show titles and captions", isOn: $settings.showCaptions).toggleStyle(.checkbox).controlSize(.small)
                        settingRow("Large size") {
                            Picker("", selection: $settings.largeLongEdge) {
                                ForEach([1600, 2048, 2560, 3200], id: \.self) { Text("\($0) px").tag($0) }
                            }
                            .labelsHidden()
                        }
                        TextField("Watermark (optional)", text: $settings.watermarkText).textFieldStyle(.roundedBorder).controlSize(.small)
                        Text("Makes a folder with index.html and the photographs. It works offline and on any web host; nothing is uploaded.")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        PhotoCountNote(count: photos.count, selectedCount: library.selection.count)
                        OutputStatus()
                    }
                } footer: {
                    PanelFooter {
                        Button("Export Gallery…") {
                            let protected = Set(((try? library.catalogue?.photos()) ?? []).map(\.originalPath))
                            output.exportWeb(settings: settings, photos: output.outputPhotos(photos, catalogue: library.catalogue),
                                             engine: develop.engine, protectedPaths: protected)
                        }
                        .disabled(photos.isEmpty || output.busy != nil)
                    }
                }
                .frame(minWidth: 240, idealWidth: 270, maxWidth: 360)
            }
            ScrollView {
                VStack(spacing: 8) {
                    Text(settings.title).font(.system(size: 26, weight: .light))
                    if !settings.subtitle.isEmpty { Text(settings.subtitle).foregroundStyle(.secondary) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10)], spacing: 10) {
                        ForEach(photos) { photo in
                            VStack(alignment: .leading, spacing: 4) {
                                ThumbnailImage(photo: photo, store: library.thumbnails)
                                    .frame(height: 120)
                                    .frame(maxWidth: .infinity)
                                if settings.showCaptions, let title = photo.title ?? photo.caption {
                                    Text(title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                    .padding(20)
                }
                .padding(.top, 30)
            }
            .foregroundStyle(settings.darkBackground ? Color(white: 0.86) : Color(white: 0.16))
            .background(settings.darkBackground ? Color(white: 0.106) : Color(white: 0.955))
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
