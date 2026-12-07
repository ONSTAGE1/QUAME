import SwiftUI
import AppKit
import RosinaCatalogue

/// Full-size preview of the focused photograph with zoom and pan.
struct LoupeView: View {
    @EnvironmentObject private var library: LibraryViewModel
    @State private var image: NSImage?
    @State private var isLoading = false
    @State private var didFail = false

    var body: some View {
        ZStack {
            Theme.background
            if let image {
                ZoomableImageView(image: image)
            } else if didFail {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Theme.warning)
                    Text("This photograph could not be opened.\nThe original file may have been moved, or the drive is not connected.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            if isLoading {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading full resolution…")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Theme.panel.opacity(0.85)))
                    .padding(.bottom, 14)
                }
            }
        }
        .task(id: library.focusedID) {
            await load()
        }
    }

    private func load() async {
        guard let photo = library.focusedPhoto else {
            image = nil
            return
        }
        didFail = false
        // Show the cached thumbnail at once, then replace it with the full image.
        image = library.thumbnails.cachedThumbnail(forPhotoID: photo.id)
        isLoading = true
        let full = await library.thumbnails.fullResolutionImage(for: photo)
        if Task.isCancelled { return }
        isLoading = false
        if let full {
            image = full
        } else {
            image = nil
            didFail = true
        }
    }
}
