import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RosinaCatalogue
import RosinaDevelop
import RosinaPresets

/// State and actions for the Presets workspace.
@MainActor
final class PresetsViewModel: ObservableObject {
    @Published private(set) var library = PresetLibrary(fileURL: AppPaths.presetsURL)
    @Published var category: PresetCategory = .portrait
    @Published var selectedID: UUID?
    /// Preset strength in percent.
    @Published var strength = 100.0
    @Published private(set) var previews: [UUID: NSImage] = [:]
    @Published var message: String?
    @Published private(set) var recipe: ReferenceMatch.Recipe?
    @Published private(set) var referenceName: String?
    @Published private(set) var isMatching = false

    private var previewTask: Task<Void, Never>?

    var presets: [Preset] { library.presets(in: category) }
    var selected: Preset? { library.all.first { $0.id == selectedID } }

    // MARK: Previews

    /// Renders each preset in the current category on the current photograph.
    func refreshPreviews(develop: DevelopViewModel) {
        previewTask?.cancel()
        previews = [:]
        let list = presets
        let base = develop.settings
        previewTask = Task { [weak self] in
            for preset in list {
                if Task.isCancelled { return }
                var settings = base
                preset.apply(to: &settings)
                if let image = await develop.renderThumbnail(settings: settings) {
                    if Task.isCancelled { return }
                    self?.previews[preset.id] = image
                }
            }
        }
    }

    // MARK: Library changes

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { message = "Presets could not be saved: \(error)" }
    }

    func saveCurrent(_ settings: EditSettings, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let preset = Preset.capture(settings, name: trimmed, category: category)
        attempt { try library.add(preset) }
        selectedID = library.userPresets.last?.id
        message = "Saved “\(trimmed)” in \(category.displayName)."
    }

    func delete(_ preset: Preset) {
        attempt { try library.remove(id: preset.id) }
        if selectedID == preset.id { selectedID = nil }
    }

    func setCameraProfile(_ preset: Preset, cameraModel: String?) {
        attempt { try library.setCameraModel(cameraModel, forPresetID: preset.id) }
    }

    func importFiles() {
        let panel = NSOpenPanel()
        panel.title = "Import Presets"
        panel.message = "Choose Lightroom / Camera Raw .xmp presets or Rosina .rosinapreset files."
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        var imported = 0, untranslated = Set<String>(), failed = 0
        for url in panel.urls {
            guard let data = try? Data(contentsOf: url) else { failed += 1; continue }
            let fallback = url.deletingPathExtension().lastPathComponent
            if url.pathExtension.lowercased() == "xmp" {
                if let result = try? XMPImport.importPreset(from: data, fallbackName: fallback, category: category) {
                    attempt { try library.add(result.preset) }
                    untranslated.formUnion(result.unsupported)
                    imported += 1
                } else { failed += 1 }
            } else if var preset = try? PresetLibrary.importPreset(from: data) {
                if preset.name.isEmpty { preset.name = fallback }
                attempt { try library.add(preset) }
                imported += 1
            } else { failed += 1 }
        }
        var parts = ["Imported \(imported) preset\(imported == 1 ? "" : "s")"]
        if failed > 0 { parts.append("\(failed) could not be read") }
        if !untranslated.isEmpty {
            parts.append("not translated: \(untranslated.sorted().prefix(6).joined(separator: ", "))\(untranslated.count > 6 ? "…" : "")")
        }
        message = parts.joined(separator: " · ")
    }

    func export(_ preset: Preset) {
        let panel = NSSavePanel()
        panel.title = "Export Preset"
        panel.nameFieldStringValue = "\(preset.name).rosinapreset"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PresetLibrary.exportData(preset).write(to: url, options: .atomic)
            message = "Exported “\(preset.name)”."
        } catch {
            message = "Export failed: \(error.localizedDescription)"
        }
    }

    // MARK: Reference matching

    /// Compares a reference photograph with the current one and proposes a recipe.
    func matchReference(to photo: PhotoRecord?) {
        guard let photo else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Reference Photograph"
        panel.message = "Rosina analyses the reference on this Mac. The file is only read."
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let reference = panel.url else { return }
        isMatching = true
        recipe = nil
        let target = photo.originalURL
        Task { [weak self] in
            let stats = await Task.detached(priority: .userInitiated) {
                (ImageStatistics.measure(url: reference), ImageStatistics.measure(url: target))
            }.value
            guard let self else { return }
            self.isMatching = false
            guard let referenceStats = stats.0, let targetStats = stats.1 else {
                self.message = "One of the photographs could not be read."
                return
            }
            self.recipe = ReferenceMatch.recipe(reference: referenceStats, target: targetStats)
            self.referenceName = reference.lastPathComponent
        }
    }

    func clearRecipe() {
        recipe = nil
        referenceName = nil
    }
}
