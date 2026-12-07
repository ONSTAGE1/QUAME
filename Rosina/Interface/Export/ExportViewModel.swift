import SwiftUI
import AppKit
import RosinaCatalogue
import RosinaDevelop
import RosinaExport
import RosinaRender

/// State and actions for the Export workspace.
@MainActor
final class ExportViewModel: ObservableObject {
    struct Status {
        var completed: Int
        var total: Int
        var fileName: String
    }

    @Published var settings = ExportSettings() { didSet { if settings != oldValue { persist() } } }
    @Published private(set) var customPresets: [ExportPreset] = []
    @Published private(set) var status: Status?
    @Published private(set) var lastSummary: ExportSummary?

    private let settingsKey = "rosina.export.settings"
    private let presetsKey = "rosina.export.presets"
    private var cancellation: CancellationFlag?

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: settingsKey),
           let saved = try? JSONDecoder().decode(ExportSettings.self, from: data) {
            settings = saved
        }
        if let data = defaults.data(forKey: presetsKey),
           let saved = try? JSONDecoder().decode([ExportPreset].self, from: data) {
            customPresets = saved
        }
    }

    var presets: [ExportPreset] { ExportPreset.builtIn + customPresets }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    private func persistPresets() {
        if let data = try? JSONEncoder().encode(customPresets) {
            UserDefaults.standard.set(data, forKey: presetsKey)
        }
    }

    /// Applies a preset, keeping the current output folder.
    func apply(_ preset: ExportPreset) {
        var next = preset.settings
        next.outputFolder = settings.outputFolder
        settings = next
    }

    func savePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        customPresets.append(ExportPreset(name: trimmed, settings: settings))
        persistPresets()
    }

    func deletePreset(_ preset: ExportPreset) {
        customPresets.removeAll { $0.id == preset.id }
        persistPresets()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Export Folder"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputFolder = url.path
        }
    }

    func export(_ photos: [PhotoRecord], catalogue: Catalogue?, engine: RenderEngine) {
        guard status == nil, !photos.isEmpty, !settings.outputFolder.isEmpty, let catalogue else { return }
        let items = photos.map { photo -> ExportItem in
            var edit = EditSettings()
            if let stored = try? catalogue.edit(photoID: photo.id),
               let decoded = try? JSONDecoder().decode(EditSettings.self, from: stored.settings) {
                edit = decoded
            }
            return ExportItem(photo: photo, settings: edit)
        }
        let protectedPaths = Set(((try? catalogue.photos()) ?? []).map(\.originalPath))
        let exportSettings = settings
        let flag = CancellationFlag()
        cancellation = flag
        lastSummary = nil
        status = Status(completed: 0, total: items.count, fileName: "Preparing…")

        Task.detached(priority: .userInitiated) { [weak self] in
            let exporter = Exporter(engine: engine)
            let summary = exporter.export(
                items: items, settings: exportSettings, protectedPaths: protectedPaths,
                progress: { progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.status != nil else { return }
                        self.status = Status(completed: progress.completed, total: progress.total,
                                             fileName: progress.currentFileName)
                    }
                },
                isCancelled: { flag.isCancelled })
            await MainActor.run { [weak self] in
                self?.status = nil
                self?.cancellation = nil
                self?.lastSummary = summary
            }
        }
    }

    func cancel() {
        cancellation?.cancel()
    }

    func revealOutputFolder() {
        guard !settings.outputFolder.isEmpty else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: settings.outputFolder, isDirectory: true))
    }
}
