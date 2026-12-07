import SwiftUI
import AppKit
import RosinaCatalogue
import RosinaLibrary

/// State and actions for the Library workspace. All catalogue changes go
/// through here so the interface always reflects what is stored.
@MainActor
final class LibraryViewModel: ObservableObject {
    enum ViewMode { case grid, loupe, compare, survey }

    /// What the Library is showing.
    enum Source: Equatable {
        case all
        case folder(String)
        case collection(Int64)
        case smartCollection(Int64)
        case keyword(String)
    }

    struct ImportStatus {
        var completed: Int
        var total: Int
        var fileName: String
    }

    @Published private(set) var photos: [PhotoRecord] = []
    @Published private(set) var folders: [FolderSummary] = []
    @Published private(set) var cameraModels: [String] = []
    @Published private(set) var collections: [Catalogue.CollectionRecord] = []
    @Published private(set) var keywordCounts: [(name: String, count: Int)] = []
    @Published private(set) var source: Source = .all
    /// Shows the import sheet (sources, copy options, keywords).
    @Published var showImportSheet = false
    @Published var pendingImportSources: [URL] = []
    @Published private(set) var totalCount = 0

    @Published var filter = PhotoFilter() {
        didSet { if filter != oldValue { reload() } }
    }
    @Published var sortOrder: PhotoSortOrder = .captureDateNewest {
        didSet { if sortOrder != oldValue { reload() } }
    }
    @Published var selection: Set<Int64> = []
    @Published var focusedID: Int64?
    @Published var viewMode: ViewMode = .grid
    @Published var thumbnailSize: Double = 180
    @Published var importStatus: ImportStatus?
    @Published var notice: String?
    @Published private(set) var startupError: String?

    /// Called with newly imported photographs after an import finishes.
    var onPhotosImported: (([PhotoRecord]) -> Void)?

    /// Number of columns currently shown by the grid; used for up/down navigation.
    var gridColumnCount = 1

    let thumbnails: ThumbnailStore
    let catalogue: Catalogue?
    private let importService: ImportService?
    private var importCancellation: CancellationFlag?
    private var anchorID: Int64?

    init() {
        thumbnails = ThumbnailStore(generator: ThumbnailGenerator(cacheDirectory: AppPaths.thumbnailDirectory))
        do {
            let catalogue = try Catalogue(url: AppPaths.catalogueURL)
            self.catalogue = catalogue
            self.importService = ImportService(catalogue: catalogue, metadataReader: ImageIOMetadataReader())
        } catch {
            self.catalogue = nil
            self.importService = nil
            self.startupError = "The catalogue could not be opened at \(AppPaths.catalogueURL.path).\n\(error)"
        }
        reload()
    }

    // MARK: Derived state

    var focusedPhoto: PhotoRecord? {
        guard let focusedID else { return nil }
        return photos.first { $0.id == focusedID }
    }

    var selectedPhotos: [PhotoRecord] {
        photos.filter { selection.contains($0.id) }
    }

    var catalogueLocation: URL { AppPaths.catalogueURL }

    // MARK: Loading

    func reload() {
        guard let catalogue else { return }
        do {
            var effective = filter
            if case .smartCollection(let id) = source {
                effective.photoIDs = smartCollectionMembers(id)
            }
            photos = try catalogue.photos(matching: effective, sortedBy: sortOrder)
            collections = try catalogue.collections()
            keywordCounts = try catalogue.keywordCounts()
            folders = try catalogue.folders()
            cameraModels = try catalogue.cameraModels()
            totalCount = try catalogue.photoCount()
        } catch {
            notice = "Could not read the catalogue: \(error)"
        }
        let visible = Set(photos.map(\.id))
        selection = selection.intersection(visible)
        if let focusedID, !visible.contains(focusedID) {
            self.focusedID = selection.first ?? photos.first?.id
        }
        if let focusedID = self.focusedID, selection.isEmpty {
            selection = [focusedID]
        }
        if photos.isEmpty { viewMode = .grid }
    }

    /// Shows a folder, collection, smart collection or keyword, keeping the
    /// rating, flag and text filters as they are.
    func show(_ newSource: Source) {
        source = newSource
        var next = filter
        next.folderPath = nil
        next.collectionID = nil
        next.keyword = nil
        switch newSource {
        case .all, .smartCollection: break
        case .folder(let path): next.folderPath = path
        case .collection(let id): next.collectionID = id
        case .keyword(let name): next.keyword = name
        }
        if next == filter { reload() } else { filter = next }
    }

    private func smartCollectionMembers(_ id: Int64) -> Set<Int64> {
        guard let catalogue, let record = collections.first(where: { $0.id == id }) ?? (try? catalogue.collections())?.first(where: { $0.id == id }),
              let data = record.smartRules, let smart = SmartCollection.decode(data) else { return [] }
        let all = (try? catalogue.photos()) ?? []
        let keywords = (try? catalogue.keywordsByPhoto()) ?? [:]
        let edited = (try? catalogue.editedPhotoIDs()) ?? []
        let now = Date()
        return Set(all.filter { smart.matches($0, keywords: keywords[$0.id] ?? [], edited: edited.contains($0.id), now: now) }.map(\.id))
    }

    /// Number of photographs a smart collection currently holds.
    func smartCollectionCount(_ id: Int64) -> Int { smartCollectionMembers(id).count }

    // MARK: Flags, titles, keywords, virtual copies

    func setFlag(_ flag: PhotoFlag) {
        setFlag(flag, forPhotoIDs: targetIDs)
    }

    func setFlag(_ flag: PhotoFlag, forPhotoIDs ids: [Int64]) {
        guard let catalogue, !ids.isEmpty else { return }
        do {
            try catalogue.setFlag(flag, forPhotoIDs: ids)
            refreshRecords(ids)
        } catch {
            notice = "Could not save the flag: \(error)"
        }
    }

    func setTitle(_ title: String, caption: String, for photo: PhotoRecord) {
        guard let catalogue else { return }
        try? catalogue.setTitle(title, caption: caption, forPhotoID: photo.id)
        refreshRecords([photo.id])
    }

    func keywords(for photo: PhotoRecord) -> [String] {
        (try? catalogue?.keywords(forPhotoID: photo.id)) ?? []
    }

    /// Adds comma-separated keywords to the selection.
    func addKeywords(_ text: String) {
        guard let catalogue, !targetIDs.isEmpty else { return }
        try? catalogue.addKeywords([text], toPhotoIDs: targetIDs)
        keywordCounts = (try? catalogue.keywordCounts()) ?? keywordCounts
        objectWillChange.send()
    }

    func removeKeyword(_ name: String) {
        guard let catalogue, !targetIDs.isEmpty else { return }
        try? catalogue.removeKeyword(name, fromPhotoIDs: targetIDs)
        reload()
    }

    /// Makes a virtual copy of the focused photograph and selects it.
    func createVirtualCopy() {
        guard let catalogue, let focused = focusedPhoto else { return }
        do {
            if let copy = try catalogue.createVirtualCopy(of: focused.id) {
                reload()
                if photos.contains(where: { $0.id == copy.id }) { select(copy) }
                notice = "Made a virtual copy of \(focused.fileName). No file was copied."
            }
        } catch {
            notice = "Could not make a virtual copy: \(error)"
        }
    }

    // MARK: Locations

    /// Places the selection at a location, or clears it with `nil`.
    func setLocation(_ coordinate: (latitude: Double, longitude: Double)?) {
        guard let catalogue, !targetIDs.isEmpty else { return }
        do {
            try catalogue.setLocation(latitude: coordinate?.latitude, longitude: coordinate?.longitude, forPhotoIDs: targetIDs)
            refreshRecords(targetIDs)
        } catch {
            notice = "Could not save the location: \(error)"
        }
    }

    // MARK: Collections

    @discardableResult
    func createCollection(named name: String, addingSelection: Bool) -> Int64? {
        guard let catalogue else { return nil }
        do {
            let id = try catalogue.createCollection(name: name)
            if addingSelection { try catalogue.addToCollection(id: id, photoIDs: targetIDs) }
            reload()
            return id
        } catch {
            notice = "Could not create the collection: \(error)"
            return nil
        }
    }

    func saveSmartCollection(id: Int64?, name: String, rules: SmartCollection) {
        guard let catalogue else { return }
        do {
            if let id {
                try catalogue.updateCollection(id: id, name: name, smartRules: rules.data)
            } else {
                let newID = try catalogue.createCollection(name: name, smartRules: rules.data)
                source = .smartCollection(newID)
            }
            reload()
        } catch {
            notice = "Could not save the smart collection: \(error)"
        }
    }

    func deleteCollection(_ id: Int64) {
        guard let catalogue else { return }
        try? catalogue.deleteCollection(id: id)
        if source == .collection(id) || source == .smartCollection(id) { show(.all) } else { reload() }
    }

    func addSelection(toCollection id: Int64) {
        guard let catalogue, !targetIDs.isEmpty else { return }
        try? catalogue.addToCollection(id: id, photoIDs: targetIDs)
        reload()
        notice = "Added \(targetIDs.count) photograph\(targetIDs.count == 1 ? "" : "s") to the collection."
    }

    func removeSelectionFromCurrentCollection() {
        guard let catalogue, case .collection(let id) = source, !targetIDs.isEmpty else { return }
        try? catalogue.removeFromCollection(id: id, photoIDs: targetIDs)
        reload()
    }

    func clearFilters() {
        source = .all
        filter = PhotoFilter()
    }

    // MARK: Selection

    func select(_ photo: PhotoRecord, toggling: Bool = false, extendingRange: Bool = false) {
        if extendingRange, let anchorID,
           let start = photos.firstIndex(where: { $0.id == anchorID }),
           let end = photos.firstIndex(where: { $0.id == photo.id }) {
            let range = min(start, end)...max(start, end)
            selection = Set(photos[range].map(\.id))
            focusedID = photo.id
        } else if toggling {
            if selection.contains(photo.id), selection.count > 1 {
                selection.remove(photo.id)
                if focusedID == photo.id { focusedID = selection.first }
            } else {
                selection.insert(photo.id)
                focusedID = photo.id
            }
            anchorID = photo.id
        } else {
            selection = [photo.id]
            focusedID = photo.id
            anchorID = photo.id
        }
    }

    func selectAll() {
        selection = Set(photos.map(\.id))
        if focusedID == nil { focusedID = photos.first?.id }
    }

    func moveFocus(by offset: Int) {
        guard !photos.isEmpty else { return }
        let current = photos.firstIndex { $0.id == focusedID } ?? 0
        let next = min(photos.count - 1, max(0, current + offset))
        select(photos[next])
    }

    func openLoupe() {
        if focusedID == nil, let first = photos.first { select(first) }
        if focusedID != nil { viewMode = .loupe }
    }

    // MARK: Ratings and labels

    private var targetIDs: [Int64] {
        if !selection.isEmpty { return Array(selection) }
        return focusedID.map { [$0] } ?? []
    }

    func setRating(_ rating: Int) {
        setRating(rating, forPhotoIDs: targetIDs)
    }

    func setRating(_ rating: Int, forPhotoIDs ids: [Int64]) {
        guard let catalogue, !ids.isEmpty else { return }
        do {
            try catalogue.setRating(rating, forPhotoIDs: ids)
            refreshRecords(ids)
        } catch {
            notice = "Could not save the rating: \(error)"
        }
    }

    func setColorLabel(_ label: ColorLabel) {
        setColorLabel(label, forPhotoIDs: targetIDs)
    }

    func setColorLabel(_ label: ColorLabel, forPhotoIDs ids: [Int64]) {
        guard let catalogue, !ids.isEmpty else { return }
        do {
            try catalogue.setColorLabel(label, forPhotoIDs: ids)
            refreshRecords(ids)
        } catch {
            notice = "Could not save the colour label: \(error)"
        }
    }

    /// Re-reads the given records in place, so a photograph does not jump out
    /// from under the cursor the moment its rating stops matching the filter.
    private func refreshRecords(_ ids: [Int64]) {
        guard let catalogue else { return }
        let wanted = Set(ids)
        var updated = photos
        for index in updated.indices where wanted.contains(updated[index].id) {
            if let fresh = try? catalogue.photo(id: updated[index].id) {
                updated[index] = fresh
            }
        }
        photos = updated
    }

    // MARK: Import

    func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Photographs"
        panel.message = "Choose photographs or folders. Rosina references the originals and never changes them."
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            pendingImportSources = panel.urls
            showImportSheet = true
        }
    }

    func importItems(_ urls: [URL], options: ImportOptions = ImportOptions()) {
        guard let importService, importStatus == nil, !urls.isEmpty else { return }
        let flag = CancellationFlag()
        importCancellation = flag
        importStatus = ImportStatus(completed: 0, total: 0, fileName: "Scanning…")

        Task.detached(priority: .userInitiated) { [weak self] in
            let summary = importService.importItems(
                at: urls, options: options,
                progress: { progress in
                    // Keep the interface responsive: report every few files.
                    guard progress.completed % 4 == 0 || progress.completed == progress.total else { return }
                    Task { @MainActor [weak self] in
                        guard let self, self.importStatus != nil else { return }
                        self.importStatus = ImportStatus(completed: progress.completed,
                                                         total: progress.total,
                                                         fileName: progress.currentFileName)
                    }
                },
                isCancelled: { flag.isCancelled })
            await MainActor.run { [weak self] in
                self?.finishImport(summary)
            }
        }
    }

    func cancelImport() {
        importCancellation?.cancel()
    }

    private func finishImport(_ summary: ImportSummary) {
        importStatus = nil
        importCancellation = nil
        thumbnails.prepareThumbnails(for: summary.imported)
        reload()
        if let first = summary.imported.first, photos.contains(where: { $0.id == first.id }) {
            select(first)
        }

        var parts: [String] = []
        parts.append("Imported \(summary.imported.count) photograph\(summary.imported.count == 1 ? "" : "s")")
        if summary.alreadyInCatalogue > 0 { parts.append("\(summary.alreadyInCatalogue) already in catalogue") }
        if summary.unsupported > 0 { parts.append("\(summary.unsupported) unsupported files skipped") }
        if !summary.failures.isEmpty { parts.append("\(summary.failures.count) failed") }
        if summary.wasCancelled { parts.append("import cancelled") }
        notice = parts.joined(separator: " · ")
        if !summary.imported.isEmpty { onPhotosImported?(summary.imported) }
    }

    // MARK: Changed files

    /// Finds photographs whose files were changed on disk since they were
    /// catalogued (for example saved by an app opened with Edit In), updates
    /// their details and rebuilds their thumbnails. Returns the changed ids.
    @discardableResult
    func refreshChangedFiles() async -> [Int64] {
        guard let catalogue else { return [] }
        let photos = (try? catalogue.photos()) ?? []
        let changed: [(Int64, Int64, Date?)] = await Task.detached(priority: .utility) {
            photos.compactMap { photo in
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: photo.originalPath),
                      let modified = attributes[.modificationDate] as? Date else { return nil }
                guard let known = photo.fileModifiedAt, modified.timeIntervalSince(known) > 1 else { return nil }
                return (photo.id, (attributes[.size] as? NSNumber)?.int64Value ?? photo.fileSize, modified)
            }
        }.value
        guard !changed.isEmpty else { return [] }
        for (id, size, modified) in changed {
            try? catalogue.updateFileInfo(photoID: id, fileSize: size, modifiedAt: modified, pixelWidth: nil, pixelHeight: nil)
        }
        let ids = changed.map(\.0)
        thumbnails.forget(photoIDs: ids)
        reload()
        return ids
    }

    // MARK: Catalogue maintenance

    /// Removes the selected photographs from the catalogue. Originals stay on disk.
    func removeSelectionFromCatalogue() {
        guard let catalogue else { return }
        let ids = targetIDs
        guard !ids.isEmpty else { return }
        do {
            try catalogue.removeFromCatalogue(ids: ids)
            thumbnails.forget(photoIDs: ids)
            selection = []
            focusedID = nil
            reload()
            notice = "Removed \(ids.count) photograph\(ids.count == 1 ? "" : "s") from the catalogue. Original files were not changed."
        } catch {
            notice = "Could not remove from the catalogue: \(error)"
        }
    }

    func revealInFinder(_ photo: PhotoRecord) {
        NSWorkspace.shared.activateFileViewerSelecting([photo.originalURL])
    }

    // MARK: Keyboard

    /// Handles single-key Library shortcuts. Returns `true` when the key was used.
    func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 123: moveFocus(by: -1); return true                       // left
        case 124: moveFocus(by: 1); return true                        // right
        case 126:                                                      // up
            moveFocus(by: viewMode == .grid ? -gridColumnCount : -1); return true
        case 125:                                                      // down
            moveFocus(by: viewMode == .grid ? gridColumnCount : 1); return true
        case 36, 49:                                                   // return, space
            if viewMode == .grid { openLoupe() } else { viewMode = .grid }
            return true
        case 53:                                                       // escape
            if viewMode != .grid { viewMode = .grid; return true }
            return false
        default: break
        }
        guard let character = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch character {
        case "0", "1", "2", "3", "4", "5":
            setRating(Int(character) ?? 0); return true
        case "6": setColorLabel(.red); return true
        case "7": setColorLabel(.yellow); return true
        case "8": setColorLabel(.green); return true
        case "9": setColorLabel(.blue); return true
        case "g": viewMode = .grid; return true
        case "e": openLoupe(); return true
        case "c": viewMode = selection.count >= 2 ? .compare : viewMode; return true
        case "n": if selection.count >= 2 { viewMode = .survey }; return true
        case "p": setFlag(.picked); return true
        case "x": setFlag(.rejected); return true
        case "u": setFlag(.none); return true
        default: return false
        }
    }
}

/// A thread-safe flag used to cancel a running import.
final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
    }
}
