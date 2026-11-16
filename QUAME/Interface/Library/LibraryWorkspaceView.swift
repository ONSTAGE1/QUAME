import SwiftUI
import UniformTypeIdentifiers
import QuameCatalogue

/// The Library workspace: source list, filter bar, grid or loupe, info panel
/// and filmstrip. Side panels are resizable by dragging their dividers.
struct LibraryWorkspaceView: View {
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
            HSplitView {
                LibrarySourcePanel()
                    .frame(minWidth: 170, idealWidth: 210, maxWidth: 340)
                centre
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                InfoPanelView()
                    .frame(minWidth: 230, idealWidth: 280, maxWidth: 420)
            }
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                handleDrop(providers)
            }
        }
    }

    private var centre: some View {
        VStack(spacing: 0) {
            LibraryFilterBar()
            Rectangle().fill(Theme.divider).frame(height: 1)
            Group {
                if library.totalCount == 0 {
                    EmptyLibraryView()
                } else if library.photos.isEmpty {
                    NoMatchesView()
                } else if library.viewMode == .grid {
                    PhotoGridView()
                } else {
                    LoupeView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !library.photos.isEmpty {
                Rectangle().fill(Theme.divider).frame(height: 1)
                FilmstripView()
                    .frame(height: 84)
            }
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
            Task { @MainActor in library.importItems(collector.urls) }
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
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44, weight: .thin))
                .foregroundStyle(Theme.gold.opacity(0.7))
            Text("Your catalogue is empty")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            Text("Import photographs or a whole session folder, or drop them here.\nOriginals stay exactly where they are and are never changed.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                library.presentImportPanel()
            } label: {
                Text("Import Photographs…")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.gold))
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
    }
}

private struct NoMatchesView: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        VStack(spacing: 12) {
            Text("No photographs match the current search and filters")
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary)
            Button("Clear Search and Filters") { library.clearFilters() }
        }
    }
}

/// Left panel inside the Library: the catalogue's folders.
struct LibrarySourcePanel: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                SectionHeading(title: "Catalogue")
                    .padding(.bottom, 6)
                sourceRow(title: "All Photographs", systemImage: "square.grid.2x2",
                          count: library.totalCount, isSelected: library.filter.folderPath == nil) {
                    library.filter.folderPath = nil
                }

                SectionHeading(title: "Folders")
                    .padding(.top, 16)
                    .padding(.bottom, 6)
                if library.folders.isEmpty {
                    Text("Imported folders appear here.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                ForEach(library.folders) { folder in
                    sourceRow(title: folder.name, systemImage: "folder",
                              count: folder.photoCount,
                              isSelected: library.filter.folderPath == folder.path) {
                        library.filter.folderPath = folder.path
                    }
                    .help(folder.path)
                }
            }
            .padding(12)
        }
        .background(Theme.panel)
    }

    private func sourceRow(title: String, systemImage: String, count: Int, isSelected: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 11))
                    .frame(width: 16)
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("\(count)")
                    .foregroundStyle(Theme.textTertiary)
            }
            .font(.system(size: 12))
            .foregroundStyle(isSelected ? Theme.gold : Theme.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5).fill(isSelected ? Theme.goldMuted : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Filter and view controls above the grid.
struct LibraryFilterBar: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 2) {
                modeButton(.grid, systemImage: "square.grid.3x3", help: "Grid (G)")
                modeButton(.loupe, systemImage: "rectangle", help: "Loupe (E)")
            }

            HStack(spacing: 4) {
                Text("≥").foregroundStyle(Theme.textTertiary)
                RatingControl(rating: library.filter.minimumRating, starSize: 11) { value in
                    library.filter.minimumRating = value
                }
            }
            .help("Show photographs with at least this rating")

            Menu {
                Button("Any Label") { library.filter.colorLabel = nil }
                Divider()
                ForEach(ColorLabel.allCases, id: \.self) { label in
                    Button(label == .none ? "No Label" : label.displayName) {
                        library.filter.colorLabel = label
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if let label = library.filter.colorLabel, label != .none {
                        Circle().fill(Theme.color(for: label)).frame(width: 8, height: 8)
                    }
                    Text(labelFilterTitle)
                }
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

            if library.filter.isActive {
                Button("Clear") { library.clearFilters() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.gold)
            }

            Spacer()

            Picker("", selection: $library.sortOrder) {
                ForEach(PhotoSortOrder.allCases, id: \.self) { order in
                    Text(order.displayName).tag(order)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .help("Sort order")

            if library.viewMode == .grid {
                HStack(spacing: 6) {
                    Image(systemName: "photo").font(.system(size: 9))
                    Slider(value: $library.thumbnailSize, in: 110...360)
                        .controlSize(.mini)
                        .frame(width: 110)
                        .tint(Theme.gold)
                    Image(systemName: "photo").font(.system(size: 13))
                }
                .foregroundStyle(Theme.textTertiary)
                .help("Thumbnail size")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Theme.panelRaised.opacity(0.6))
    }

    private var labelFilterTitle: String {
        guard let label = library.filter.colorLabel else { return "Any Label" }
        return label == .none ? "No Label" : label.displayName
    }

    private func modeButton(_ mode: LibraryViewModel.ViewMode, systemImage: String, help: String) -> some View {
        Button {
            if mode == .loupe { library.openLoupe() } else { library.viewMode = .grid }
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 12))
                .foregroundStyle(library.viewMode == mode ? Theme.gold : Theme.textSecondary)
                .frame(width: 28, height: 24)
                .background(RoundedRectangle(cornerRadius: 5)
                    .fill(library.viewMode == mode ? Theme.goldMuted : Color.clear))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
