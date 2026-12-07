import SwiftUI
import AppKit
import RosinaCatalogue
import RosinaDevelop
import RosinaExport
import RosinaPlugins
import RosinaRender

/// Plugins: which are switched on, the external editors for "Edit In", and
/// Pixieset delivery collections. Saved in Application Support.
@MainActor
final class PluginsViewModel: ObservableObject {
    private struct Stored: Codable {
        var disabled: [String] = []
        var editors: [ExternalEditor] = []
        var collections: [DeliveryCollection] = []
    }

    struct Progress {
        var title: String
        var completed: Int
        var total: Int
    }

    @Published private(set) var disabled: Set<String> = []
    @Published private(set) var editors: [ExternalEditor] = []
    @Published private(set) var collections: [DeliveryCollection] = []
    @Published private(set) var progress: Progress?
    @Published var message: String?

    init() {
        if let data = try? Data(contentsOf: AppPaths.pluginsURL),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            disabled = Set(stored.disabled)
            editors = stored.editors
            collections = stored.collections
        }
    }

    private func save() {
        let stored = Stored(disabled: disabled.sorted(), editors: editors, collections: collections)
        do {
            try FileManager.default.createDirectory(at: AppPaths.supportDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(stored).write(to: AppPaths.pluginsURL, options: .atomic)
        } catch {
            message = "Plugin settings could not be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Switching plugins on and off

    func isEnabled(_ id: String) -> Bool { !disabled.contains(id) }

    func setEnabled(_ id: String, _ enabled: Bool) {
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        save()
    }

    // MARK: External editors

    /// Asks for an application and adds it as an external editor.
    func addEditor() {
        let panel = NSOpenPanel()
        panel.title = "Choose an App to Edit In"
        panel.message = "Choose the application, for example your retouching app."
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        editors.append(ExternalEditor(name: ExternalEditor.displayName(forAppAt: url.path), appPath: url.path))
        save()
    }

    func updateEditor(_ editor: ExternalEditor) {
        guard let index = editors.firstIndex(where: { $0.id == editor.id }) else { return }
        editors[index] = editor
        save()
    }

    func removeEditor(_ editor: ExternalEditor) {
        editors.removeAll { $0.id == editor.id }
        save()
    }

    /// Renders each photograph with its edits as a new file, adds the files to
    /// the catalogue and opens them in the editor. Originals are not touched.
    /// When the other app saves, Rosina picks up the change the next time it
    /// becomes the active app.
    func editIn(_ editor: ExternalEditor, photos: [PhotoRecord], library: LibraryViewModel, engine: RenderEngine) {
        guard progress == nil, !photos.isEmpty, let catalogue = library.catalogue else { return }
        let appURL = URL(fileURLWithPath: editor.appPath)
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            message = "\(editor.name) is no longer at \(editor.appPath). Choose it again in Settings → Plugins."
            return
        }
        let items = photos.map { ExportItem(photo: $0, settings: Self.editSettings(for: $0.id, catalogue: catalogue)) }
        let protected = Set(((try? catalogue.photos()) ?? []).map(\.originalPath))
        let root = AppPaths.editsDirectory
        progress = Progress(title: "Preparing for \(editor.name)", completed: 0, total: items.count)

        Task.detached(priority: .userInitiated) { [weak self] in
            let exporter = Exporter(engine: engine)
            var summary = ExportSummary()
            // Keep copies grouped by the original's folder name.
            for group in Dictionary(grouping: items, by: { $0.photo.originalURL.deletingLastPathComponent().lastPathComponent }) {
                let folder = root.appendingPathComponent(group.key.isEmpty ? "Photos" : group.key, isDirectory: true).path
                let part = exporter.export(items: group.value, settings: editor.exportSettings(outputFolder: folder),
                                           protectedPaths: protected)
                summary.exportedPaths += part.exportedPaths
                summary.exported += part.exported
                summary.failures += part.failures
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = nil
                let urls = summary.exportedPaths.map { URL(fileURLWithPath: $0) }
                if !urls.isEmpty {
                    library.importItems(urls)
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration) { _, error in
                        if let error {
                            Task { @MainActor in
                                self.message = "\(editor.name) could not be opened: \(error.localizedDescription)"
                            }
                        }
                    }
                }
                var text = "Sent \(urls.count) photograph\(urls.count == 1 ? "" : "s") to \(editor.name). The copies are in Pictures › Rosina Edits and in your catalogue."
                if let failure = summary.failures.first {
                    text += " \(summary.failures.count) failed: \(failure.fileName) — \(failure.reason)"
                }
                self.message = text
            }
        }
    }

    nonisolated static func editSettings(for photoID: Int64, catalogue: Catalogue) -> EditSettings {
        guard let stored = try? catalogue.edit(photoID: photoID),
              let settings = try? JSONDecoder().decode(EditSettings.self, from: stored.settings) else { return EditSettings() }
        return settings
    }

    // MARK: Pixieset collections

    func addCollection(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        collections.append(DeliveryCollection(name: trimmed))
        save()
    }

    func updateCollection(_ collection: DeliveryCollection) {
        guard let index = collections.firstIndex(where: { $0.id == collection.id }) else { return }
        collections[index] = collection
        save()
    }

    /// Forgets the collection and which photographs were in it. Photographs and
    /// files already delivered are not touched.
    func removeCollection(_ collection: DeliveryCollection, catalogue: Catalogue?) {
        try? catalogue?.removeDeliveryCollection(collection.id)
        collections.removeAll { $0.id == collection.id }
        save()
    }

    func status(of collection: DeliveryCollection, catalogue: Catalogue?) -> DeliveryStatus {
        guard let catalogue, let members = try? catalogue.deliveryMembers(collectionID: collection.id) else {
            return DeliveryStatus()
        }
        return DeliveryStatus.classify(members, editedAt: (try? catalogue.editUpdatedDates()) ?? [:])
    }

    func add(_ photoIDs: [Int64], to collection: DeliveryCollection, catalogue: Catalogue?) {
        guard let catalogue, !photoIDs.isEmpty else { return }
        do {
            try catalogue.addToDelivery(collectionID: collection.id, photoIDs: photoIDs)
            message = "Added \(photoIDs.count) photograph\(photoIDs.count == 1 ? "" : "s") to “\(collection.name)”."
            objectWillChange.send()
        } catch {
            message = "Could not add to the collection: \(error)"
        }
    }

    func remove(_ photoIDs: [Int64], from collection: DeliveryCollection, catalogue: Catalogue?) {
        guard let catalogue, !photoIDs.isEmpty else { return }
        try? catalogue.removeFromDelivery(collectionID: collection.id, photoIDs: photoIDs)
        objectWillChange.send()
    }

    /// Exports the photographs that are new or edited since their last
    /// delivery into a fresh upload folder, records them as delivered, shows
    /// the folder and opens the collection in Pixieset for uploading.
    func deliver(_ collection: DeliveryCollection, library: LibraryViewModel, engine: RenderEngine) {
        guard progress == nil, let catalogue = library.catalogue else { return }
        let pending = status(of: collection, catalogue: catalogue).pending
        guard !pending.isEmpty else {
            message = "Everything in “\(collection.name)” has already been delivered."
            return
        }
        let photos = pending.compactMap { try? catalogue.photo(id: $0) }
        let items = photos.map { ExportItem(photo: $0, settings: Self.editSettings(for: $0.id, catalogue: catalogue)) }
        let protected = Set(((try? catalogue.photos()) ?? []).map(\.originalPath))
        let folder = collection.batchFolder(root: AppPaths.deliveryDirectory.path, date: Date())
        let settings = collection.exportSettings(outputFolder: folder)
        progress = Progress(title: "Preparing “\(collection.name)”", completed: 0, total: items.count)

        Task.detached(priority: .userInitiated) { [weak self] in
            let summary = Exporter(engine: engine).export(
                items: items, settings: settings, protectedPaths: protected,
                progress: { step in
                    Task { @MainActor [weak self] in
                        guard let self, self.progress != nil else { return }
                        self.progress?.completed = step.completed
                    }
                })
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = nil
                let now = Date()
                for file in summary.exported {
                    try? catalogue.markDelivered(collectionID: collection.id, photoID: file.photoID,
                                                 exportedPath: file.path, at: now)
                }
                if !summary.exported.isEmpty {
                    NSWorkspace.shared.open(URL(fileURLWithPath: folder, isDirectory: true))
                    if DeliveryCollection.isValidPixiesetURL(collection.url), let url = URL(string: collection.url) {
                        NSWorkspace.shared.open(url)
                    }
                }
                var text = "Prepared \(summary.exported.count) photograph\(summary.exported.count == 1 ? "" : "s") for “\(collection.name)”. Drag them from the open folder into Pixieset's uploader."
                if !summary.failures.isEmpty {
                    text += " \(summary.failures.count) failed: \(summary.failures[0].fileName) — \(summary.failures[0].reason)"
                }
                self.message = text
                self.objectWillChange.send()
            }
        }
    }
}
