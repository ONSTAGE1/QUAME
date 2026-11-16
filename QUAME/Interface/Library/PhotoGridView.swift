import SwiftUI
import AppKit
import QuameCatalogue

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
    private let spacing: CGFloat = 10
    private let padding: CGFloat = 14

    var body: some View {
        GeometryReader { geometry in
            let cellWidth = CGFloat(library.thumbnailSize)
            let available = max(geometry.size.width - padding * 2, cellWidth)
            let columnCount = max(1, Int((available + spacing) / (cellWidth + spacing)))
            let columns = Array(repeating: GridItem(.fixed(cellWidth), spacing: spacing), count: columnCount)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: spacing) {
                        ForEach(library.photos) { photo in
                            PhotoGridCell(photo: photo,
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
    let size: CGFloat
    let isSelected: Bool
    let isFocused: Bool

    var body: some View {
        VStack(spacing: 5) {
            ThumbnailImage(photo: photo, store: library.thumbnails)
                .frame(width: size - 16, height: size - 16)

            HStack(spacing: 5) {
                if photo.colorLabel != .none {
                    Circle()
                        .fill(Theme.color(for: photo.colorLabel))
                        .frame(width: 8, height: 8)
                }
                Text(photo.fileName)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 2)
                RatingBadge(rating: photo.rating)
                if photo.isRaw {
                    Text("RAW")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.gold)
                }
            }
            .frame(height: 12)
        }
        .padding(8)
        .frame(width: size)
        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Theme.panelRaised : Theme.cell.opacity(0.55)))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isFocused ? Theme.gold : (isSelected ? Theme.gold.opacity(0.45) : Color.clear),
                              lineWidth: isFocused ? 2 : 1)
        )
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
    }
}

/// Context menu shared by the grid and the filmstrip. Acts on the whole
/// selection when the clicked photograph is part of it.
struct PhotoContextMenu: View {
    @EnvironmentObject private var library: LibraryViewModel
    let photo: PhotoRecord

    private var ids: [Int64] {
        library.selection.contains(photo.id) ? Array(library.selection) : [photo.id]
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
        Divider()
        Button("Show in Finder") { library.revealInFinder(photo) }
        Divider()
        Button("Remove from Catalogue (Keeps Original)") {
            if !library.selection.contains(photo.id) { library.select(photo) }
            library.removeSelectionFromCatalogue()
        }
    }
}
