import SwiftUI
import AppKit
import RosinaCatalogue

/// Loads and shows one thumbnail, with a placeholder while it is prepared.
struct ThumbnailImage: View {
    let photo: PhotoRecord
    let store: ThumbnailStore
    @State private var image: NSImage?
    @State private var didFail = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .overlay(Rectangle().strokeBorder(Color.black.opacity(0.55), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.45), radius: 2, y: 1)
            } else if didFail {
                VStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle")
                    Text("No preview").font(.system(size: 9))
                }
                .foregroundStyle(Theme.textTertiary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: photo.id) {
            image = store.cachedThumbnail(forPhotoID: photo.id)
            didFail = false
            if image == nil {
                let loaded = await store.thumbnail(for: photo)
                if Task.isCancelled { return }
                image = loaded
                didFail = loaded == nil
            }
        }
    }
}

/// The thumbnail grid.
struct PhotoGridView: View {
    @EnvironmentObject private var library: LibraryViewModel
    private let spacing: CGFloat = 3
    private let padding: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            let cellWidth = CGFloat(library.thumbnailSize)
            let available = max(geometry.size.width - padding * 2, cellWidth)
            let columnCount = max(1, Int((available + spacing) / (cellWidth + spacing)))
            let columns = Array(repeating: GridItem(.fixed(cellWidth), spacing: spacing), count: columnCount)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: spacing) {
                        ForEach(Array(library.photos.enumerated()), id: \.element.id) { index, photo in
                            PhotoGridCell(photo: photo,
                                          index: index,
                                          size: cellWidth,
                                          isSelected: library.selection.contains(photo.id),
                                          isFocused: library.focusedID == photo.id)
                                .id(photo.id)
                        }
                    }
                    .padding(padding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: library.focusedID) { _, newValue in
                    if let newValue { proxy.scrollTo(newValue) }
                }
                .onAppear {
                    library.gridColumnCount = columnCount
                    if let focused = library.focusedID { proxy.scrollTo(focused) }
                }
                .onChange(of: columnCount) { _, newValue in
                    library.gridColumnCount = newValue
                }
            }
        }
        .background(Theme.background)
    }
}

private struct PhotoGridCell: View {
    @EnvironmentObject private var library: LibraryViewModel
    let photo: PhotoRecord
    let index: Int
    let size: CGFloat
    let isSelected: Bool
    let isFocused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(isFocused ? Theme.cellFocused : (isSelected ? Theme.cellSelected : Theme.cell))
            if photo.colorLabel != .none {
                Rectangle().fill(Theme.color(for: photo.colorLabel).opacity(isSelected ? 0.42 : 0.3))
            }
            // Large, faint position number in the corner of the cell.
            Text("\(index + 1)")
                .font(.system(size: max(16, size * 0.2), weight: .bold))
                .foregroundStyle(Color.white.opacity(0.07))
                .padding(.leading, 6)
                .padding(.top, 1)
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Text(photo.displayName)
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: size * 0.6, alignment: .trailing)
                }
                .padding(.horizontal, 6)
                .frame(height: 16)
                ThumbnailImage(photo: photo, store: library.thumbnails)
                    .frame(width: size * 0.82, height: size * 0.66)
                    .frame(maxHeight: .infinity)
                    .opacity(photo.flag == .rejected ? 0.35 : 1)
                HStack(spacing: 4) {
                    if photo.flag == .picked {
                        Image(systemName: "flag.fill").font(.system(size: 8)).foregroundStyle(Theme.accent)
                    } else if photo.flag == .rejected {
                        Image(systemName: "xmark.square.fill").font(.system(size: 8)).foregroundStyle(Theme.textSecondary)
                    }
                    if photo.isVirtualCopy {
                        Image(systemName: "square.on.square").font(.system(size: 8)).foregroundStyle(Theme.textTertiary)
                            .help("Virtual copy")
                    }
                    RatingBadge(rating: photo.rating)
                    Spacer(minLength: 2)
                    if photo.isRaw {
                        Text("RAW")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .padding(.horizontal, 7)
                .frame(height: 16)
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .overlay(Rectangle().strokeBorder(isFocused ? Color.white.opacity(0.35) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            let modifiers = NSEvent.modifierFlags
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                library.select(photo)
                library.openLoupe()
            } else {
                library.select(photo,
                               toggling: modifiers.contains(.command),
                               extendingRange: modifiers.contains(.shift))
            }
        }
        .contextMenu {
            PhotoContextMenu(photo: photo)
        }
        .help(photo.fileName)
    }
}

/// Context menu shared by the grid and the filmstrip. Acts on the whole
/// selection when the clicked photograph is part of it.
struct PhotoContextMenu: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var plugins: PluginsViewModel
    let photo: PhotoRecord

    private var ids: [Int64] {
        library.selection.contains(photo.id) ? Array(library.selection) : [photo.id]
    }

    private var targetPhotos: [PhotoRecord] {
        library.selection.contains(photo.id) ? library.selectedPhotos : [photo]
    }

    var body: some View {
        Menu("Rating") {
            ForEach(0...5, id: \.self) { value in
                Button(value == 0 ? "No Rating" : String(repeating: "★", count: value)) {
                    library.setRating(value, forPhotoIDs: ids)
                }
            }
        }
        Menu("Colour Label") {
            ForEach(ColorLabel.allCases, id: \.self) { label in
                Button(label.displayName) {
                    library.setColorLabel(label, forPhotoIDs: ids)
                }
            }
        }
        if plugins.isEnabled("edit-in") {
            Menu("Edit In") {
                if plugins.editors.isEmpty {
                    Text("Add apps in Settings › Plugins")
                }
                ForEach(plugins.editors) { editor in
                    Button(editor.name) {
                        plugins.editIn(editor, photos: targetPhotos, library: library, engine: develop.engine)
                    }
                }
            }
        }
        if plugins.isEnabled("pixieset") && !plugins.collections.isEmpty {
            Menu("Add to Pixieset Collection") {
                ForEach(plugins.collections) { collection in
                    Button(collection.name) {
                        plugins.add(targetPhotos.map(\.id), to: collection, catalogue: library.catalogue)
                    }
                }
            }
        }
        Menu("Flag") {
            Button("Pick") { library.setFlag(.picked, forPhotoIDs: ids) }
            Button("Reject") { library.setFlag(.rejected, forPhotoIDs: ids) }
            Button("Unflag") { library.setFlag(.none, forPhotoIDs: ids) }
        }
        if !library.collections.filter({ !$0.isSmart }).isEmpty {
            Menu("Add to Collection") {
                ForEach(library.collections.filter { !$0.isSmart }) { collection in
                    Button(collection.name) {
                        if !library.selection.contains(photo.id) { library.select(photo) }
                        library.addSelection(toCollection: collection.id)
                    }
                }
            }
        }
        if case .collection = library.source {
            Button("Remove from This Collection") {
                if !library.selection.contains(photo.id) { library.select(photo) }
                library.removeSelectionFromCurrentCollection()
            }
        }
        Button("Create Virtual Copy") {
            library.select(photo)
            library.createVirtualCopy()
        }
        Divider()
        Button("Show in Finder") { library.revealInFinder(photo) }
        Divider()
        Button("Remove from Catalogue (Keeps Original)") {
            if !library.selection.contains(photo.id) { library.select(photo) }
            library.removeSelectionFromCatalogue()
        }
    }
}
