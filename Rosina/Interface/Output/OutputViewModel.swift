import SwiftUI
import AppKit
import PDFKit
import RosinaCatalogue
import RosinaDevelop
import RosinaOutput
import RosinaPlugins
import RosinaRender

/// Shared work for the output modules: which photographs to use, rendering
/// them with their edits, and writing PDFs and web galleries.
@MainActor
final class OutputViewModel: ObservableObject {
    @Published private(set) var busy: String?
    @Published var message: String?

    /// The selected photographs, or every photograph in view when fewer than two are selected.
    func photos(from library: LibraryViewModel) -> [PhotoRecord] {
        library.selection.count >= 2 ? library.selectedPhotos : library.photos
    }

    func outputPhotos(_ photos: [PhotoRecord], catalogue: Catalogue?) -> [OutputPhoto] {
        guard let catalogue else { return [] }
        return photos.map { OutputPhoto(photo: $0, settings: PluginsViewModel.editSettings(for: $0.id, catalogue: catalogue)) }
    }

    /// The photograph rendered with its edits, no larger than `maxDimension`.
    func rendered(_ photo: PhotoRecord, catalogue: Catalogue?, engine: RenderEngine, maxDimension: Int) async -> NSImage? {
        guard let catalogue else { return nil }
        let settings = PluginsViewModel.editSettings(for: photo.id, catalogue: catalogue)
        let image: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let source = try? engine.loadSource(url: photo.originalURL, isRaw: photo.isRaw, maxDimension: maxDimension)
            else { return nil }
            return engine.renderCGImage(source: source, settings: settings)
        }.value
        return image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    private func savePanel(_ name: String, type: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.init(filenameExtension: type) ?? .pdf]
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Writes the print layout to a PDF, then prints it or keeps it.
    func print(layout: PrintLayout, photos: [OutputPhoto], engine: RenderEngine, saveOnly: Bool) {
        guard busy == nil, !photos.isEmpty else { return }
        let url: URL
        if saveOnly {
            guard let chosen = savePanel("Rosina Print.pdf", type: "pdf") else { return }
            url = chosen
        } else {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("Rosina Print \(UUID().uuidString).pdf")
        }
        busy = "Preparing pages…"
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try PDFWriter(engine: engine).writePrint(layout: layout, photos: photos, to: url, progress: { done, total in
                    Task { @MainActor in self?.busy = "Preparing page \(done) of \(total)…" }
                })
                await MainActor.run {
                    self?.busy = nil
                    if saveOnly {
                        self?.message = "Saved \(url.lastPathComponent)."
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else if let document = PDFDocument(url: url),
                              let operation = document.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleNone, autoRotate: false) {
                        operation.showsPrintPanel = true
                        operation.run()
                    }
                }
            } catch {
                await MainActor.run {
                    self?.busy = nil
                    self?.message = "Printing failed: \(error)"
                }
            }
        }
    }

    func saveBook(settings: BookSettings, pages: [BookPage], photos: [OutputPhoto], engine: RenderEngine) {
        guard busy == nil, !pages.isEmpty, let url = savePanel((settings.title.isEmpty ? "Rosina Book" : settings.title) + ".pdf", type: "pdf") else { return }
        busy = "Preparing book…"
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try PDFWriter(engine: engine).writeBook(settings: settings, pages: pages, photos: photos, to: url, progress: { done, total in
                    Task { @MainActor in self?.busy = "Preparing page \(done) of \(total)…" }
                })
                await MainActor.run {
                    self?.busy = nil
                    self?.message = "Saved \(url.lastPathComponent). Upload it to your book printer as a PDF."
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } catch {
                await MainActor.run {
                    self?.busy = nil
                    self?.message = "The book could not be saved: \(error)"
                }
            }
        }
    }

    func exportWeb(settings: WebGallerySettings, photos: [OutputPhoto], engine: RenderEngine, protectedPaths: Set<String>) {
        guard busy == nil, !photos.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Rosina makes a new folder here for the gallery."
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        busy = "Exporting gallery…"
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let folder = try WebGalleryWriter(engine: engine).write(settings: settings, photos: photos, inside: parent,
                                                                        protectedPaths: protectedPaths, progress: { done, total in
                    Task { @MainActor in self?.busy = "Exporting \(done) of \(total)…" }
                })
                await MainActor.run {
                    self?.busy = nil
                    self?.message = "Gallery saved in \(folder.lastPathComponent). Upload the whole folder to any web host."
                    NSWorkspace.shared.open(folder.appendingPathComponent("index.html"))
                }
            } catch {
                await MainActor.run {
                    self?.busy = nil
                    self?.message = "The gallery could not be exported: \(error)"
                }
            }
        }
    }
}
