import SwiftUI
import UniformTypeIdentifiers
import RosinaCatalogue

/// The Library module: navigator and folders on the left, the grid or loupe
/// with a filter bar above and a toolbar below, histogram and metadata on
/// the right, and the filmstrip along the bottom.
struct LibraryWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        if let error = library.startupError {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.warning)
                Text(error)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        } else {
            VStack(spacing: 0) {
                HSplitView {
                    if appState.showLeftPanel {
                        LibrarySourcePanel()
                            .frame(minWidth: 200, idealWidth: 240, maxWidth: 360)
                    }
                    centre
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    if appState.showRightPanel {
                        InfoPanelView()
                            .frame(minWidth: 240, idealWidth: 290, maxWidth: 420)
                    }
                }
                if appState.showFilmstrip && !library.photos.isEmpty {
                    FilmstripView()
                        .frame(height: FilmstripView.height)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                handleDrop(providers)
            }
            .sheet(isPresented: $library.showImportSheet) {
                ImportSheet()
            }
        }
    }

    private var centre: some View {
        VStack(spacing: 0) {
            if library.viewMode == .grid { LibraryFilterBar() }
            Group {
                if library.totalCount == 0 {
                    EmptyLibraryView()
                } else if library.photos.isEmpty {
                    NoMatchesView()
                } else if library.viewMode == .grid {
                    PhotoGridView()
                } else if library.viewMode == .compare {
                    CompareView()
                } else if library.viewMode == .survey {
                    SurveyView()
                } else {
                    LoupeView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            LibraryToolbar()
        }
        .background(Theme.background)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        let collector = URLCollector()
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collector.append(url) }
                group.leave()
            }
        }
        let library = self.library
        group.notify(queue: .main) {
            Task { @MainActor in
                library.pendingImportSources = collector.urls
                library.showImportSheet = true
            }
        }
        return !providers.isEmpty
    }
}

private final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    func append(_ url: URL) {
        lock.lock(); defer { lock.unlock() }
        storage.append(url)
    }

    var urls: [URL] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }
}

private struct EmptyLibraryView: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        VStack(spacing: 14) {
            Text("Your catalogue is empty")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            Text("Import photographs or a whole session folder, or drop them here.\nOriginals stay exactly where they are and are never changed.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button("Import Photographs…") { library.presentImportPanel() }
                .buttonStyle(RosinaButtonStyle(prominent: true))
                .padding(.top, 6)
        }
    }
}

private struct NoMatchesView: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        VStack(spacing: 12) {
            Text("No photographs match the current filter")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
            Button("Clear Filter") { library.clearFilters() }
                .buttonStyle(RosinaButtonStyle())
        }
    }
}

/// Left panel: navigator, catalogue, folders and collections, with Import at the foot.
struct LibrarySourcePanel: View {
    @EnvironmentObject private var library: LibraryViewModel
    @State private var editingSmart: SmartCollectionDraft?
    @State private var newCollectionName = ""
    @State private var showingNewCollection = false

    var body: some View {
        SidePanel {
            CollapsibleSection("Navigator", edge: .leading) {
                if let photo = library.focusedPhoto {
                    ThumbnailImage(photo: photo, store: library.thumbnails)
                        .frame(maxWidth: .infinity)
                        .frame(height: 150)
                        .background(Theme.background)
                } else {
                    NavigatorView(image: nil)
                }
            }
            CollapsibleSection("Catalog", edge: .leading) {
                sourceRow(title: "All Photographs", count: library.totalCount, isSelected: library.source == .all) {
                    library.show(.all)
                }
            }
            CollapsibleSection("Folders", edge: .leading) {
                if library.folders.isEmpty {
                    Text("Imported folders appear here.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                ForEach(library.folders) { folder in
                    sourceRow(title: folder.name, systemImage: "folder", count: folder.photoCount,
                              isSelected: library.source == .folder(folder.path)) {
                        library.show(.folder(folder.path))
                    }
                    .help(folder.path)
                }
            }
            CollapsibleSection("Collections", edge: .leading, accessory: {
                Menu {
                    Button("New Collection…") { showingNewCollection = true }
                    Button("New Smart Collection…") { editingSmart = SmartCollectionDraft() }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }, content: {
                if library.collections.isEmpty {
                    Text("Use + to make a collection of chosen photographs, or a smart collection that fills itself from rules.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(library.collections) { collection in
                    let source: LibraryViewModel.Source = collection.isSmart ? .smartCollection(collection.id) : .collection(collection.id)
                    sourceRow(title: collection.name, systemImage: collection.isSmart ? "gearshape.2" : "rectangle.stack",
                              count: collection.isSmart ? library.smartCollectionCount(collection.id) : collection.photoCount,
                              isSelected: library.source == source) {
                        library.show(source)
                    }
                    .contextMenu {
                        if collection.isSmart {
                            Button("Edit Smart Collection…") { editingSmart = SmartCollectionDraft(collection) }
                        } else {
                            Button("Add Selected Photographs") { library.addSelection(toCollection: collection.id) }
                        }
                        Divider()
                        Button("Delete Collection") { library.deleteCollection(collection.id) }
                    }
                }
            })
        } footer: {
            PanelFooter {
                Button("Import…") { library.presentImportPanel() }
                    .disabled(library.importStatus != nil)
                    .help("Import photographs or folders (⇧⌘I)")
            }
        }
        .sheet(item: $editingSmart) { draft in
            SmartCollectionEditor(draft: draft)
        }
        .alert("New Collection", isPresented: $showingNewCollection) {
            TextField("Name", text: $newCollectionName)
            Button("Create with Selected") {
                if let id = library.createCollection(named: newCollectionName, addingSelection: true) {
                    library.show(.collection(id))
                }
                newCollectionName = ""
            }
            Button("Create Empty") {
                library.createCollection(named: newCollectionName, addingSelection: false)
                newCollectionName = ""
            }
            Button("Cancel", role: .cancel) { newCollectionName = "" }
        } message: {
            Text("A collection groups photographs from any folder. Photographs are not moved or copied.")
        }
    }

    private func sourceRow(title: String, systemImage: String? = nil, count: Int, isSelected: Bool,
                           action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 14)
            }
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text("\(count)")
                .foregroundStyle(Theme.textTertiary)
        }
        .font(.system(size: 12))
        .foregroundStyle(isSelected ? Theme.accent : Theme.textPrimary)
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(Rectangle().fill(isSelected ? Theme.selection : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

/// Filter bar above the grid: text search, rating, colour label, file kind and camera.
struct LibraryFilterBar: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        HStack(spacing: 14) {
            Text("Library Filter:")
                .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.textTertiary)
                TextField("Name, folder, camera, lens", text: $library.filter.searchText)
                    .textFieldStyle(.plain)
                    .foregroundStyle(Theme.textPrimary)
                if !library.filter.searchText.isEmpty {
                    Button {
                        library.filter.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .frame(width: 230)
            .background(RoundedRectangle(cornerRadius: 3).fill(Theme.background))

            HStack(spacing: 4) {
                Text("Rating ≥").foregroundStyle(Theme.textTertiary)
                RatingControl(rating: library.filter.minimumRating, starSize: 10) { value in
                    library.filter.minimumRating = value
                }
            }

            Picker("", selection: $library.filter.flag) {
                ForEach(FlagFilter.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()

            Menu {
                Button("Any Label") { library.filter.colorLabel = nil }
                Divider()
                ForEach(ColorLabel.allCases, id: \.self) { label in
                    Button(label == .none ? "No Label" : label.displayName) {
                        library.filter.colorLabel = label
                    }
                }
            } label: {
                Text(labelFilterTitle)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Picker("", selection: $library.filter.fileKind) {
                Text("All Files").tag(FileKindFilter.all)
                Text("RAW").tag(FileKindFilter.raw)
                Text("Non-RAW").tag(FileKindFilter.nonRaw)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()

            Picker("", selection: $library.filter.cameraModel) {
                Text("All Cameras").tag(String?.none)
                ForEach(library.cameraModels, id: \.self) { model in
                    Text(model).tag(String?.some(model))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()

            Spacer()

            if library.filter.isActive {
                Button("None") { library.clearFilters() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textPrimary)
                    .help("Clear every filter")
            }
        }
        .font(.system(size: 11))
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 1) }
    }

    private var labelFilterTitle: String {
        guard let label = library.filter.colorLabel else { return "Any Label" }
        return label == .none ? "No Label" : label.displayName
    }
}

/// Toolbar under the grid or loupe: view mode, sort order, rating and
/// labels for the selection, and thumbnail size.
struct LibraryToolbar: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 2) {
                modeButton(.grid, systemImage: "square.grid.3x3", help: "Grid (G)")
                modeButton(.loupe, systemImage: "rectangle", help: "Loupe (E)")
                modeButton(.compare, systemImage: "rectangle.split.2x1", help: "Compare two selected photographs (C)")
                modeButton(.survey, systemImage: "rectangle.split.3x3", help: "Survey the selected photographs (N)")
            }

            HStack(spacing: 4) {
                Text("Sort:").foregroundStyle(Theme.textTertiary)
                Picker("", selection: $library.sortOrder) {
                    ForEach(PhotoSortOrder.allCases, id: \.self) { order in
                        Text(order.displayName).tag(order)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }

            if let photo = library.focusedPhoto {
                FlagControl(flag: photo.flag) { library.setFlag($0) }
                RatingControl(rating: photo.rating, starSize: 11) { library.setRating($0) }
                ColorLabelControl(label: photo.colorLabel) { library.setColorLabel($0) }
            }

            Spacer()

            if library.viewMode == .grid {
                HStack(spacing: 6) {
                    Text("Thumbnails").foregroundStyle(Theme.textTertiary)
                    TrackSlider(value: $library.thumbnailSize, range: 110...360)
                        .frame(width: 110)
                }
                .help("Thumbnail size")
            }
        }
        .font(.system(size: 11))
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.divider).frame(height: 1) }
    }

    private func modeButton(_ mode: LibraryViewModel.ViewMode, systemImage: String, help: String) -> some View {
        Button {
            switch mode {
            case .loupe: library.openLoupe()
            case .grid: library.viewMode = .grid
            case .compare, .survey: if library.selection.count >= 2 { library.viewMode = mode }
            }
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 11))
                .foregroundStyle(library.viewMode == mode ? Theme.accent : Theme.textSecondary)
                .frame(width: 26, height: 20)
                .background(RoundedRectangle(cornerRadius: 3)
                    .fill(library.viewMode == mode ? Theme.buttonFill : Theme.panelRaised))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.buttonBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
