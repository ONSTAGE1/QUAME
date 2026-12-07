import SwiftUI
import AppKit
import RosinaCatalogue

/// The filmstrip along the bottom of the window: an information bar with the
/// source, counts and current file, above a strip of the photographs in view.
struct FilmstripView: View {
    static let height: CGFloat = 108

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 2) {
                        ForEach(library.photos) { photo in
                            FilmstripCell(photo: photo,
                                          isSelected: library.selection.contains(photo.id),
                                          isFocused: library.focusedID == photo.id)
                                .id(photo.id)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                }
                .onChange(of: library.focusedID) { _, newValue in
                    if let newValue {
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(newValue, anchor: .center) }
                    }
                }
                .onAppear {
                    if let focused = library.focusedID { proxy.scrollTo(focused, anchor: .center) }
                }
            }
            .background(Theme.background)
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.divider).frame(height: 1) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                appState.workspace = .library
                library.viewMode = .grid
            } label: {
                Image(systemName: "square.grid.3x3")
            }
            .buttonStyle(.plain)
            .help("Library grid")
            Button {
                appState.workspace = .library
                library.openLoupe()
            } label: {
                Image(systemName: "rectangle")
            }
            .buttonStyle(.plain)
            .help("Library loupe")

            Text(sourceName)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Text("\(library.photos.count) photos / \(library.selection.count) selected"
                 + (library.focusedPhoto.map { " / \($0.fileName)" } ?? ""))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button {
                appState.showFilmstrip = false
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.plain)
            .help("Hide filmstrip (F6)")
        }
        .font(.system(size: 11))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(Theme.chrome)
    }

    private var sourceName: String {
        if let folder = library.filter.folderPath {
            return "Folder : " + URL(fileURLWithPath: folder).lastPathComponent
        }
        return "All Photographs"
    }
}

private struct FilmstripCell: View {
    @EnvironmentObject private var library: LibraryViewModel
    let photo: PhotoRecord
    let isSelected: Bool
    let isFocused: Bool

    var body: some View {
        ZStack {
            Rectangle().fill(isFocused ? Theme.cellFocused : (isSelected ? Theme.cellSelected : Theme.cell))
            if photo.colorLabel != .none {
                Rectangle().fill(Theme.color(for: photo.colorLabel).opacity(0.35))
            }
            ThumbnailImage(photo: photo, store: library.thumbnails)
                .padding(5)
        }
        .frame(width: 104, height: 78)
        .overlay(alignment: .bottomTrailing) {
            if photo.rating > 0 {
                RatingBadge(rating: photo.rating)
                    .padding(3)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            let modifiers = NSEvent.modifierFlags
            library.select(photo,
                           toggling: modifiers.contains(.command),
                           extendingRange: modifiers.contains(.shift))
        }
        .contextMenu {
            PhotoContextMenu(photo: photo)
        }
        .help(photo.fileName)
    }
}
