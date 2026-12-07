import SwiftUI
import AppKit
import CoreImage
import RosinaCatalogue
import RosinaDevelop
import RosinaRender

/// State and actions for the Develop workspace. Edits live in `settings`;
/// every committed change is recorded in `history` and saved to the catalogue.
/// The original photograph is only ever read.
@MainActor
final class DevelopViewModel: ObservableObject {
    static let previewSize = 2560

    @Published private(set) var photo: PhotoRecord?
    @Published var settings = EditSettings()
    @Published private(set) var history = EditHistory()
    @Published private(set) var previewImage: NSImage?
    @Published private(set) var isLoading = false
    @Published private(set) var loadFailed = false
    @Published var showBefore = false { didSet { if showBefore != oldValue { scheduleRender() } } }
    @Published var isCropping = false { didSet { if isCropping != oldValue { scheduleRender() } } }
    @Published var selectedMaskID: UUID? { didSet { if selectedMaskID != oldValue { scheduleRender() } } }
    @Published var showMaskOverlay = true { didSet { if showMaskOverlay != oldValue { scheduleRender() } } }

    // Retouching (Portrait, Hair, Fabric, Magic Studio)
    /// The brush being painted with. While set, the preview shows the
    /// unrotated, uncropped photograph so strokes land where they are drawn.
    @Published var activeBrush: BrushLayer? { didSet { if activeBrush != oldValue { scheduleRender() } } }
    /// Spot removal tool: click on the photograph to remove a spot.
    @Published var spotTool = false { didSet { if spotTool != oldValue { scheduleRender() } } }
    @Published var spotMode: Spot.Mode = .heal
    /// New spot radius as a fraction of the photograph's longest edge.
    @Published var spotRadius = 0.012
    @Published var selectedSpotID: UUID?
    /// The brush mask being painted (or erased), when painting.
    @Published var maskPaint: MaskPaintTarget? { didSet { if maskPaint != oldValue { scheduleRender() } } }
    /// Brush radius as a fraction of the photograph's longest edge.
    @Published var brushRadius = 0.015
    @Published var retouchOverlay: RetouchOverlay? { didSet { if retouchOverlay != oldValue { scheduleRender() } } }
    /// Side-by-side comparison with a draggable divider.
    @Published var isComparing = false { didSet { if isComparing != oldValue { scheduleRender() } } }
    @Published private(set) var beforeImage: NSImage?

    let engine = RenderEngine()
    private var catalogue: Catalogue?
    private var source: CIImage?
    private var loadGeneration = 0
    private var renderTask: Task<Void, Never>?
    private var needsRender = false

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    // MARK: Loading

    func load(_ newPhoto: PhotoRecord?, catalogue: Catalogue?) {
        guard newPhoto?.id != photo?.id else { return }
        self.catalogue = catalogue
        photo = newPhoto
        source = nil
        previewImage = nil
        loadFailed = false
        isCropping = false
        showBefore = false
        selectedMaskID = nil
        activeBrush = nil
        beforeImage = nil
        spotTool = false
        selectedSpotID = nil
        maskPaint = nil
        history = EditHistory()
        settings = EditSettings()
        loadGeneration += 1
        snapshots = []
        if let newPhoto, let catalogue { snapshots = (try? catalogue.snapshots(photoID: newPhoto.id)) ?? [] }
        guard let newPhoto else {
            isLoading = false
            return
        }

        if let stored = try? catalogue?.edit(photoID: newPhoto.id),
           let savedSettings = try? JSONDecoder().decode(EditSettings.self, from: stored.settings) {
            if let data = stored.history,
               let savedHistory = try? JSONDecoder().decode(EditHistory.self, from: data),
               savedHistory.current == savedSettings {
                history = savedHistory
            } else {
                history.record("Saved Edit", savedSettings)
            }
            settings = savedSettings
        }

        isLoading = true
        let generation = loadGeneration
        let engine = self.engine
        let url = newPhoto.originalURL
        let isRaw = newPhoto.isRaw
        Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                try? engine.loadSource(url: url, isRaw: isRaw, maxDimension: DevelopViewModel.previewSize)
            }.value
            guard let self, self.loadGeneration == generation else { return }
            self.isLoading = false
            self.source = image
            self.loadFailed = image == nil
            self.scheduleRender()
        }
    }

    /// Reloads the current photograph's edit after it was changed in the
    /// catalogue by something other than this view model.
    func reloadFromCatalogue() {
        guard let current = photo else { return }
        photo = nil
        load(current, catalogue: catalogue)
    }

    // MARK: Rendering

    /// Renders the preview in the background. Requests made while a render is
    /// running are coalesced, so dragging a slider never queues up work.
    func scheduleRender() {
        guard source != nil else { return }
        if renderTask != nil {
            needsRender = true
            return
        }
        renderTask = Task { @MainActor [weak self] in
            while true {
                guard let self, let source = self.source, let photo = self.photo else {
                    self?.renderTask = nil
                    return
                }
                self.needsRender = false
                let settings = self.settings
                var options = RenderOptions()
                options.bypassAdjustments = self.showBefore
                options.applyCrop = !self.isCropping
                options.maskOverlayID = self.showMaskOverlay && !self.showBefore ? self.selectedMaskID : nil
                options.retouchOverlay = self.showBefore ? nil : self.retouchOverlay
                // Painting and spot tools work on the whole, unrotated photograph.
                options.bypassGeometry = self.activeBrush != nil || self.spotTool || self.maskPaint != nil
                let wantsBefore = self.isComparing && self.activeBrush == nil
                let engine = self.engine
                let key = photo.originalPath
                let rendered = await Task.detached(priority: .userInitiated) {
                    engine.renderCGImage(source: source, settings: settings, options: options, cacheKey: key)
                }.value
                if let rendered, self.photo?.id == photo.id {
                    self.previewImage = NSImage(cgImage: rendered,
                                                size: NSSize(width: rendered.width, height: rendered.height))
                }
                if wantsBefore {
                    var beforeOptions = options
                    beforeOptions.bypassAdjustments = true
                    beforeOptions.retouchOverlay = nil
                    beforeOptions.maskOverlayID = nil
                    let before = await Task.detached(priority: .userInitiated) {
                        engine.renderCGImage(source: source, settings: settings, options: beforeOptions, cacheKey: key)
                    }.value
                    if let before, self.photo?.id == photo.id {
                        self.beforeImage = NSImage(cgImage: before, size: NSSize(width: before.width, height: before.height))
                    }
                }
                if !self.needsRender {
                    self.renderTask = nil
                    return
                }
            }
        }
    }

    // MARK: Editing

    /// A binding that changes an adjustment live. Call `commit` when the
    /// change is complete to record it in the history.
    func binding(_ id: AdjustmentID) -> Binding<Double> {
        Binding(
            get: { [weak self] in self?.settings[id] ?? 0 },
            set: { [weak self] newValue in
                guard let self else { return }
                var value = newValue
                if let range = Adjustments.descriptor(id)?.range {
                    value = min(max(value, range.lowerBound), range.upperBound)
                }
                guard self.settings[id] != value else { return }
                self.settings[id] = value
                self.scheduleRender()
            })
    }

    /// Records the current settings as a history step and saves them.
    func commit(_ label: String) {
        if history.record(label, settings) { save() }
    }

    /// Applies a change, re-renders and records it in one step.
    func update(_ label: String, _ change: (inout EditSettings) -> Void) {
        change(&settings)
        scheduleRender()
        commit(label)
    }

    func reset(_ ids: [AdjustmentID], label: String) {
        update(label) { settings in
            for id in ids { settings[id] = Adjustments.defaultValue(id) }
        }
    }

    func resetAll() {
        update("Reset All") { $0 = EditSettings() }
        selectedMaskID = nil
        isCropping = false
    }

    func undo() { restore(history.undo()) }
    func redo() { restore(history.redo()) }
    func jump(to index: Int) { restore(history.jump(to: index)) }

    private func restore(_ restored: EditSettings?) {
        guard let restored else { return }
        settings = restored
        if let selectedMaskID, !restored.masks.contains(where: { $0.id == selectedMaskID }) {
            self.selectedMaskID = nil
        }
        save()
        scheduleRender()
    }

    private func save() {
        guard let catalogue, let photo else { return }
        do {
            if settings.isDefault && history.steps.count <= 1 {
                try catalogue.removeEdit(photoID: photo.id)
            } else {
                try catalogue.saveEdit(photoID: photo.id,
                                       settings: JSONEncoder().encode(settings),
                                       history: JSONEncoder().encode(history))
            }
        } catch {
            NSLog("Rosina: could not save edit: \(error)")
        }
    }

    // MARK: Geometry

    /// Pixel size of the image the crop rectangle refers to (after rotation
    /// and perspective, before cropping), at preview resolution.
    var uncroppedSize: CGSize {
        guard let source else { return .zero }
        var width = Double(source.extent.width), height = Double(source.extent.height)
        if settings.quarterTurns % 2 != 0 { swap(&width, &height) }
        let inner = Geometry.perspectiveInnerRect(vertical: settings[.perspectiveVertical],
                                                  horizontal: settings[.perspectiveHorizontal])
        return CGSize(width: width * inner.width, height: height * inner.height)
    }

    /// Width-to-height ratio the crop must keep, or `nil` for a free crop.
    var cropAspectRatio: Double? {
        let size = uncroppedSize
        return Geometry.aspectRatio(settings.cropAspect, originalWidth: Double(size.width),
                                    originalHeight: Double(size.height))
    }

    func setCropAspect(_ identifier: String) {
        let size = uncroppedSize
        update("Crop Aspect \(identifier)") { settings in
            settings.cropAspect = identifier
            if let ratio = Geometry.aspectRatio(identifier, originalWidth: Double(size.width),
                                                originalHeight: Double(size.height)) {
                settings.crop = Geometry.centredCrop(aspect: ratio, imageWidth: Double(size.width),
                                                     imageHeight: Double(size.height))
            }
        }
    }

    func rotate(clockwise: Bool) {
        update(clockwise ? "Rotate Right" : "Rotate Left") { settings in
            settings.quarterTurns = (settings.quarterTurns + (clockwise ? 1 : 3)) % 4
            settings.crop = .full
        }
    }

    func resetCrop() {
        update("Reset Crop") { settings in
            settings.crop = .full
            settings.cropAspect = "free"
            settings.quarterTurns = 0
            settings.flipHorizontal = false
            settings.flipVertical = false
            settings[.straighten] = 0
            settings[.perspectiveVertical] = 0
            settings[.perspectiveHorizontal] = 0
        }
    }

    // MARK: Masks

    var selectedMask: Mask? {
        settings.masks.first { $0.id == selectedMaskID }
    }

    func addMask(_ kind: MaskKind) {
        let mask = Mask(kind: kind, name: "\(kind.displayName) \(settings.masks.count + 1)")
        update("Add \(kind.displayName)") { $0.masks.append(mask) }
        selectedMaskID = mask.id
    }

    func removeMask(_ id: UUID) {
        if selectedMaskID == id { selectedMaskID = nil }
        update("Remove Mask") { $0.masks.removeAll { $0.id == id } }
    }

    func updateMask(_ id: UUID, label: String, _ change: (inout Mask) -> Void) {
        update(label) { settings in
            if let index = settings.masks.firstIndex(where: { $0.id == id }) { change(&settings.masks[index]) }
        }
    }

    private func liveMaskBinding(_ id: UUID, get: @escaping (Mask) -> Double,
                                 set: @escaping (inout Mask, Double) -> Void) -> Binding<Double> {
        Binding(
            get: { [weak self] in
                self?.settings.masks.first { $0.id == id }.map(get) ?? 0
            },
            set: { [weak self] newValue in
                guard let self, let index = self.settings.masks.firstIndex(where: { $0.id == id }) else { return }
                set(&self.settings.masks[index], newValue)
                self.scheduleRender()
            })
    }

    func maskParameterBinding(_ id: UUID, _ parameter: MaskParameter) -> Binding<Double> {
        liveMaskBinding(id, get: { $0.parameter(parameter.key) }, set: { mask, value in
            mask.parameters[parameter.key] = min(max(value, parameter.range.lowerBound), parameter.range.upperBound)
        })
    }

    func maskAdjustmentBinding(_ id: UUID, _ descriptor: AdjustmentDescriptor) -> Binding<Double> {
        liveMaskBinding(id, get: { $0.adjustments[descriptor.id.rawValue] ?? descriptor.defaultValue }, set: { mask, value in
            let clamped = min(max(value, descriptor.range.lowerBound), descriptor.range.upperBound)
            if clamped == descriptor.defaultValue {
                mask.adjustments.removeValue(forKey: descriptor.id.rawValue)
            } else {
                mask.adjustments[descriptor.id.rawValue] = clamped
            }
        })
    }

    // MARK: Snapshots

    @Published private(set) var snapshots: [Catalogue.SnapshotRecord] = []

    func loadSnapshots() {
        guard let catalogue, let photo else { snapshots = []; return }
        snapshots = (try? catalogue.snapshots(photoID: photo.id)) ?? []
    }

    /// Saves the current settings under a name, to come back to later.
    func createSnapshot(named name: String) {
        guard let catalogue, let photo, let data = try? JSONEncoder().encode(settings) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let label = trimmed.isEmpty ? Self.snapshotFormatter.string(from: Date()) : trimmed
        try? catalogue.addSnapshot(photoID: photo.id, name: label, settings: data)
        loadSnapshots()
    }

    func applySnapshot(_ snapshot: Catalogue.SnapshotRecord) {
        guard let restored = try? JSONDecoder().decode(EditSettings.self, from: snapshot.settings) else { return }
        update("Snapshot: \(snapshot.name)") { $0 = restored }
    }

    func deleteSnapshot(_ snapshot: Catalogue.SnapshotRecord) {
        try? catalogue?.deleteSnapshot(id: snapshot.id)
        loadSnapshots()
    }

    private static let snapshotFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    // MARK: Copy, paste and sync settings

    @Published private(set) var copiedSettings: EditSettings?
    @Published private(set) var copiedGroups: Set<SettingsGroup> = SettingsGroup.defaultSelection

    func copySettings(groups: Set<SettingsGroup>) {
        copiedSettings = settings
        copiedGroups = groups
    }

    /// Pastes the copied groups onto photographs, one undoable step each.
    @discardableResult
    func pasteSettings(to photos: [PhotoRecord]) -> Int {
        guard let copied = copiedSettings else { return 0 }
        let groups = copiedGroups
        return applyToPhotos(photos, label: "Paste Settings") { $0 = $0.applying(groups, from: copied) }
    }

    /// Applies the chosen groups of the current photograph's settings to other photographs.
    @discardableResult
    func syncSettings(groups: Set<SettingsGroup>, to photos: [PhotoRecord]) -> Int {
        let source = settings
        let others = photos.filter { $0.id != photo?.id }
        return applyToPhotos(others, label: "Sync Settings") { $0 = $0.applying(groups, from: source) }
    }

    // MARK: Small renders

    /// Renders the current photograph with other settings at a small size,
    /// for preset previews. Masks and retouching are left out for speed.
    func renderThumbnail(settings: EditSettings, maxDimension: CGFloat = 320) async -> NSImage? {
        guard let source, let photo else { return nil }
        var light = settings
        light.masks = []
        light.retouch = RetouchSettings()
        let engine = self.engine
        let key = photo.originalPath
        let rendered = await Task.detached(priority: .utility) { () -> CGImage? in
            let longest = max(source.extent.width, source.extent.height)
            let scale = min(1, maxDimension / max(longest, 1))
            let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return engine.renderCGImage(source: small, settings: light, cacheKey: key)
        }.value
        return rendered.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    // MARK: Retouching

    func retouchBinding(_ id: RetouchID) -> Binding<Double> {
        Binding(
            get: { [weak self] in self?.settings.retouch[id] ?? 0 },
            set: { [weak self] newValue in
                guard let self else { return }
                var value = newValue
                if let range = Retouching.descriptor(id)?.range {
                    value = min(max(value, range.lowerBound), range.upperBound)
                }
                guard self.settings.retouch[id] != value else { return }
                self.settings.retouch[id] = value
                self.scheduleRender()
            })
    }

    // MARK: Spot removal

    func addSpot(x: Double, y: Double, aspect: Double) {
        let spot = Spot.at(x: x, y: y, radius: spotRadius, aspect: aspect, mode: spotMode)
        update("Spot Removal") { $0.spots.append(spot) }
        selectedSpotID = spot.id
    }

    var selectedSpot: Spot? { settings.spots.first { $0.id == selectedSpotID } }

    /// Moves a spot's source while dragging; call `commit` when done.
    func moveSpotSource(_ id: UUID, x: Double, y: Double) {
        guard let index = settings.spots.firstIndex(where: { $0.id == id }) else { return }
        settings.spots[index].sourceX = min(max(x, 0), 1)
        settings.spots[index].sourceY = min(max(y, 0), 1)
        scheduleRender()
    }

    func spotBinding(_ id: UUID, _ keyPath: WritableKeyPath<Spot, Double>) -> Binding<Double> {
        Binding(
            get: { [weak self] in self?.settings.spots.first { $0.id == id }?[keyPath: keyPath] ?? 0 },
            set: { [weak self] value in
                guard let self, let index = self.settings.spots.firstIndex(where: { $0.id == id }) else { return }
                self.settings.spots[index][keyPath: keyPath] = value
                self.scheduleRender()
            })
    }

    func setSpotMode(_ id: UUID, _ mode: Spot.Mode) {
        update("Spot \(mode.displayName)") { settings in
            if let index = settings.spots.firstIndex(where: { $0.id == id }) { settings.spots[index].mode = mode }
        }
    }

    func deleteSpot(_ id: UUID) {
        update("Delete Spot") { $0.spots.removeAll { $0.id == id } }
        if selectedSpotID == id { selectedSpotID = nil }
    }

    func clearSpots() {
        update("Clear Spots") { $0.spots = [] }
        selectedSpotID = nil
    }

    // MARK: Brush masks

    func addMaskStroke(_ stroke: BrushStroke) {
        guard let target = maskPaint else { return }
        update(target.erase ? "Erase Brush Mask" : "Paint Brush Mask") { settings in
            guard let index = settings.masks.firstIndex(where: { $0.id == target.maskID }) else { return }
            if target.erase { settings.masks[index].eraseStrokes.append(stroke) } else { settings.masks[index].strokes.append(stroke) }
        }
    }

    func addStroke(_ stroke: BrushStroke, to layer: BrushLayer) {
        guard !stroke.points.isEmpty else { return }
        update(layer.displayName) { $0.retouch[layer].append(stroke) }
    }

    func clearStrokes(_ layer: BrushLayer) {
        update("Clear \(layer.displayName)") { $0.retouch[layer] = [] }
    }

    /// Applies a change to other photographs' saved edits, as one history
    /// step each. Used for batch retouching and batch presets. Originals are
    /// not touched; each photograph's edit can be undone in Develop.
    @discardableResult
    func applyToPhotos(_ photos: [PhotoRecord], label: String, _ change: (inout EditSettings) -> Void) -> Int {
        guard let catalogue else { return 0 }
        var changed = 0
        for target in photos {
            if target.id == photo?.id {
                update(label, change)
                changed += 1
                continue
            }
            var targetSettings = EditSettings()
            var targetHistory = EditHistory()
            if let stored = try? catalogue.edit(photoID: target.id),
               let decoded = try? JSONDecoder().decode(EditSettings.self, from: stored.settings) {
                targetSettings = decoded
                if let data = stored.history, let saved = try? JSONDecoder().decode(EditHistory.self, from: data),
                   saved.current == decoded {
                    targetHistory = saved
                } else {
                    targetHistory.record("Saved Edit", decoded)
                }
            }
            change(&targetSettings)
            guard targetHistory.record(label, targetSettings),
                  let settingsData = try? JSONEncoder().encode(targetSettings),
                  let historyData = try? JSONEncoder().encode(targetHistory) else { continue }
            if (try? catalogue.saveEdit(photoID: target.id, settings: settingsData, history: historyData)) != nil {
                changed += 1
            }
        }
        return changed
    }

    // MARK: Keyboard

    func handleKey(_ event: NSEvent) -> Bool {
        if (event.keyCode == 51 || event.keyCode == 117), spotTool, let id = selectedSpotID {   // delete
            deleteSpot(id)
            return true
        }
        if event.keyCode == 53, spotTool || maskPaint != nil {   // escape leaves the tool
            spotTool = false
            maskPaint = nil
            return true
        }
        if event.keyCode == 36, isCropping {        // return closes the crop tool
            isCropping = false
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "\\": showBefore.toggle(); return true
        case "r": isCropping.toggle(); return true
        case "q":
            spotTool.toggle()
            if spotTool { isCropping = false; maskPaint = nil }
            return true
        default: return false
        }
    }
}

/// Which brush mask is being painted, and whether strokes erase.
struct MaskPaintTarget: Equatable {
    var maskID: UUID
    var erase: Bool
}
