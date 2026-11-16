import SwiftUI
import AppKit
import QuameCatalogue

/// Horizontal strip of the current photographs along the bottom of the workspace.
struct FilmstripView: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(library.photos) { photo in
                        FilmstripCell(photo: photo,
                                      isSelected: library.selection.contains(photo.id),
                                      isFocused: library.focusedID == photo.id)
                            .id(photo.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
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
        .background(Theme.panel)
    }
}

private struct FilmstripCell: View {
    @EnvironmentObject private var library: LibraryViewModel
    let photo: PhotoRecord
    let isSelected: Bool
    let isFocused: Bool

    var body: some View {
        ThumbnailImage(photo: photo, store: library.thumbnails)
            .frame(width: 92, height: 64)
            .background(Theme.cell.opacity(0.5))
            .overlay(alignment: .bottomLeading) {
                if photo.colorLabel != .none {
                    Rectangle()
                        .fill(Theme.color(for: photo.colorLabel))
                        .frame(height: 3)
                }
            }
            .overlay(
                Rectangle().strokeBorder(isFocused ? Theme.gold : (isSelected ? Theme.gold.opacity(0.45) : Color.clear),
                                         lineWidth: isFocused ? 2 : 1)
            )
            .opacity(isSelected || isFocused ? 1 : 0.72)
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
    }
}
