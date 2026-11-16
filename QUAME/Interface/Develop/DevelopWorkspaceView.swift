import SwiftUI
import QuameCatalogue

/// The Develop workspace: history, preview, adjustments and filmstrip.
struct DevelopWorkspaceView: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel

    var body: some View {
        Group {
            if library.photos.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 40, weight: .thin))
                        .foregroundStyle(Theme.gold.opacity(0.7))
                    Text("Import photographs in the Library to start developing.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
            } else {
                HSplitView {
                    HistoryPanel()
                        .frame(minWidth: 160, idealWidth: 200, maxWidth: 300)
                    centre
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    DevelopAdjustmentPanel()
                        .frame(minWidth: 270, idealWidth: 310, maxWidth: 420)
                }
            }
        }
        .task(id: library.focusedID) {
            if library.focusedID == nil, let first = library.photos.first { library.select(first) }
            develop.load(library.focusedPhoto, catalogue: library.catalogue)
        }
    }

    private var centre: some View {
        VStack(spacing: 0) {
            toolbar
            Rectangle().fill(Theme.divider).frame(height: 1)
            ZStack {
                Theme.background
                if let image = develop.previewImage {
                    if develop.isCropping {
                        CropEditorView(image: image)
                    } else {
                        ZoomableImageView(image: image)
                    }
                } else if develop.loadFailed {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Theme.warning)
                        Text("This photograph could not be opened.\nThe original file may have been moved, or the drive is not connected.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                } else {
                    ProgressView()
                }
                if develop.showBefore {
                    VStack {
                        Text("BEFORE")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(1.5)
                            .foregroundStyle(Theme.gold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Theme.panel.opacity(0.85)))
                            .padding(.top, 12)
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(Theme.divider).frame(height: 1)
            FilmstripView()
                .frame(height: 84)
        }
        .background(Theme.background)
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text(develop.photo?.fileName ?? "")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            if !develop.settings.isDefault {
                Text("EDITED")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.gold)
            }
            Spacer()
            Toggle(isOn: $develop.showBefore) {
                Label("Before", systemImage: "rectangle.lefthalf.inset.filled")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Show the photograph before adjustments (\\)")
            Toggle(isOn: $develop.isCropping) {
                Label("Crop", systemImage: "crop")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Crop tool (R)")
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Theme.panelRaised.opacity(0.6))
    }
}
