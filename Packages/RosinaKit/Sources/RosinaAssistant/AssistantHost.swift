import Foundation
import RosinaCatalogue
import RosinaClaude
import RosinaCulling
import RosinaDevelop
import RosinaPresets

/// Carries out Rosina's approved tools against the catalogue. Used by the
/// Claude panel inside the application and by the MCP server.
///
/// It has no way to delete, move or write to an original photograph: edits
/// are stored as settings in the catalogue, and every edit is one undoable
/// history step.
public final class AssistantHost: ToolHost, @unchecked Sendable {
    private let catalogue: Catalogue
    private let presetsURL: URL?

    /// Measures a photograph's tone and colour. Supplied on macOS; without it
    /// `get_image_statistics` reports that it is unavailable.
    public var statistics: ((URL) -> ImageStatistics?)?
    /// The culling weights currently chosen by the user.
    public var weights: () -> CullingWeights = { CullingWeights() }
    /// Interface actions. When `nil` (outside the application) the tools report that.
    public var onSelectPhotos: (([Int64]) -> Void)?
    public var onPrepareExport: ((JSONValue) -> Void)?

    public init(catalogue: Catalogue, presetsURL: URL?) {
        self.catalogue = catalogue
        self.presetsURL = presetsURL
    }

    // MARK: Shared lookups

    private struct Snapshot {
        var photos: [PhotoRecord]
        var analyses: [Int64: ImageAnalysis]
        var overrides: [Int64: CullCategory]
        var result: CullingResult
        var edited: Set<Int64>

        func category(_ id: Int64) -> CullCategory? { overrides[id] ?? result.categories[id] }
    }

    private func snapshot() throws -> Snapshot {
        let photos = try catalogue.photos(sortedBy: .captureDateOldest)
        var analyses: [Int64: ImageAnalysis] = [:]
        let decoder = JSONDecoder()
        for (id, data) in try catalogue.cullingAnalyses() {
            if let analysis = try? decoder.decode(ImageAnalysis.self, from: data) { analyses[id] = analysis }
        }
        var overrides: [Int64: CullCategory] = [:]
        for (id, raw) in try catalogue.cullingUserCategories() {
            if let category = CullCategory(rawValue: raw) { overrides[id] = category }
        }
        let inputs = photos.compactMap { photo in
            analyses[photo.id].map { CullInput(id: photo.id, captureDate: photo.captureDate, analysis: $0) }
        }
        return Snapshot(photos: photos, analyses: analyses, overrides: overrides,
                        result: Culling.evaluate(inputs, weights: weights()), edited: try catalogue.editedPhotoIDs())
    }

    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private func row(_ photo: PhotoRecord, _ state: Snapshot) -> JSONValue {
        var object: [String: JSONValue] = [
            "id": .int(photo.id), "file_name": .string(photo.fileName), "folder": .string(photo.folderPath),
            "rating": .number(Double(photo.rating)), "color_label": .string(photo.colorLabel.displayName.lowercased()),
            "is_raw": .bool(photo.isRaw), "edited": .bool(state.edited.contains(photo.id)),
            "camera": .optional(photo.cameraModel), "lens": .optional(photo.lensModel),
        ]
        if let iso = photo.iso { object["iso"] = .number(Double(iso)) }
        if let aperture = photo.aperture { object["aperture"] = .number(aperture) }
        if let shutter = photo.shutterSpeed, shutter > 0 {
            object["shutter"] = .string(shutter >= 1 ? "\(shutter) s" : "1/\(Int((1 / shutter).rounded())) s")
        }
        if let focal = photo.focalLength { object["focal_length_mm"] = .number(focal) }
        if let date = photo.captureDate { object["capture_date"] = .string(Self.dateFormatter.string(from: date)) }
        if let score = state.result.scores[photo.id] {
            object["score"] = .number(score.total.rounded())
            object["flags"] = .array(score.flags.map { .string(Self.issueName($0)) })
            object["faces"] = .number(Double(state.analyses[photo.id]?.faces.count ?? 0))
        } else {
            object["analysed"] = .bool(false)
        }
        if let category = state.category(photo.id) { object["category"] = .string(category.rawValue) }
        if state.overrides[photo.id] != nil { object["category_set_by_user"] = .bool(true) }
        if let group = state.result.group(of: photo.id) {
            object["group"] = .object(["size": .number(Double(group.members.count)),
                                       "is_best": .bool(group.best == photo.id), "burst": .bool(group.isBurst)])
        }
        return .object(object)
    }

    private static func issueName(_ flag: CullFlag) -> String {
        switch flag {
        case .eyesClosed: return "closed_eyes"
        case .outOfFocus: return "out_of_focus"
        case .motionBlur: return "motion_blur"
        case .overexposed: return "overexposed"
        case .underexposed: return "underexposed"
        }
    }

    private static func flag(named name: String) -> CullFlag? {
        CullFlag.allCases.first { issueName($0) == name }
    }

    private func photoIDs(_ input: JSONValue) throws -> [Int64] {
        guard let values = input["photo_ids"]?.arrayValue, !values.isEmpty else {
            throw ToolError("photo_ids must be a non-empty list of photograph ids.")
        }
        let ids = values.compactMap { $0.intValue.map(Int64.init) }
        guard ids.count == values.count else { throw ToolError("photo_ids must contain whole numbers only.") }
        guard ids.count <= 2000 else { throw ToolError("At most 2000 photographs per call.") }
        return ids
    }

    /// Splits ids into those in the catalogue and those that are not.
    private func resolve(_ ids: [Int64]) throws -> (found: [PhotoRecord], missing: [Int64]) {
        var found: [PhotoRecord] = [], missing: [Int64] = []
        for id in ids {
            if let photo = try catalogue.photo(id: id) { found.append(photo) } else { missing.append(id) }
        }
        return (found, missing)
    }

    private func loadEdit(_ id: Int64) -> (settings: EditSettings, history: EditHistory) {
        var settings = EditSettings(), history = EditHistory()
        if let stored = try? catalogue.edit(photoID: id),
           let decoded = try? JSONDecoder().decode(EditSettings.self, from: stored.settings) {
            settings = decoded
            if let data = stored.history, let saved = try? JSONDecoder().decode(EditHistory.self, from: data),
               saved.current == decoded {
                history = saved
            } else {
                history.record("Saved Edit", decoded)
            }
        }
        return (settings, history)
    }

    /// Changes photographs' edit settings, each as one undoable history step.
    private func modifyEdits(_ ids: [Int64], label: String, _ change: (inout EditSettings) -> Void) throws -> JSONValue {
        let (found, missing) = try resolve(ids)
        var changed = 0
        for photo in found {
            var (settings, history) = loadEdit(photo.id)
            change(&settings)
            guard history.record(label, settings) else { continue }
            try catalogue.saveEdit(photoID: photo.id, settings: JSONEncoder().encode(settings),
                                   history: JSONEncoder().encode(history))
            changed += 1
        }
        var result: [String: JSONValue] = ["changed": .number(Double(changed)),
                                           "note": .string("Each change is one undoable step in the photograph's history.")]
        if !missing.isEmpty { result["unknown_photo_ids"] = .array(missing.map(JSONValue.int)) }
        return .object(result)
    }

    private func validatedAdjustments(_ input: JSONValue?) throws -> [(AdjustmentID, Double)] {
        guard let object = input?.objectValue, !object.isEmpty else {
            throw ToolError("adjustments must be an object of adjustment id to number.")
        }
        var result: [(AdjustmentID, Double)] = [], unknown: [String] = []
        for (key, value) in object.sorted(by: { $0.key < $1.key }) {
            guard let descriptor = Adjustments.descriptor(AdjustmentID(key)), let number = value.doubleValue else {
                unknown.append(key)
                continue
            }
            result.append((descriptor.id, min(max(number, descriptor.range.lowerBound), descriptor.range.upperBound)))
        }
        guard unknown.isEmpty else {
            throw ToolError("Unknown or non-numeric adjustments: \(unknown.joined(separator: ", ")). Call list_adjustments for valid ids.")
        }
        return result
    }

    private func presetLibrary() -> PresetLibrary { PresetLibrary(fileURL: presetsURL) }

    private func preset(named name: String?) throws -> Preset {
        guard let name, let preset = presetLibrary().all.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
        else { throw ToolError("No preset named \"\(name ?? "")\". Call list_presets for the available names.") }
        return preset
    }

    // MARK: ToolHost

    public func perform(tool: String, input: JSONValue) throws -> JSONValue {
        switch tool {
        case "get_session_info":
            let state = try snapshot()
            let dates = state.photos.compactMap(\.captureDate)
            var categories: [String: JSONValue] = [:]
            for category in CullCategory.allCases {
                categories[category.rawValue] = .number(Double(state.photos.filter { state.category($0.id) == category }.count))
            }
            return .object([
                "photographs": .number(Double(state.photos.count)),
                "folders": .array(try catalogue.folders().map { .object(["path": .string($0.path), "photographs": .number(Double($0.photoCount))]) }),
                "cameras": .array(try catalogue.cameraModels().map(JSONValue.string)),
                "first_capture": .optional(dates.min().map(Self.dateFormatter.string(from:))),
                "last_capture": .optional(dates.max().map(Self.dateFormatter.string(from:))),
                "rated": .number(Double(state.photos.filter { $0.rating > 0 }.count)),
                "edited": .number(Double(state.photos.filter { state.edited.contains($0.id) }.count)),
                "analysed_for_culling": .number(Double(state.photos.filter { state.analyses[$0.id] != nil }.count)),
                "culling_categories": .object(categories),
            ])

        case "list_photos":
            let state = try snapshot()
            var photos = state.photos
            if let folder = input["folder"]?.stringValue { photos = photos.filter { $0.folderPath == folder } }
            if let rating = input["min_rating"]?.doubleValue { photos = photos.filter { Double($0.rating) >= rating } }
            if let raw = input["category"]?.stringValue {
                guard let category = CullCategory(rawValue: raw) else { throw ToolError("Unknown category \"\(raw)\".") }
                photos = photos.filter { state.category($0.id) == category }
            }
            if let score = input["min_score"]?.doubleValue {
                photos = photos.filter { (state.result.scores[$0.id]?.total ?? -1) >= score }
            }
            if let faces = input["has_faces"]?.boolValue {
                photos = photos.filter { photo in state.analyses[photo.id].map { !$0.faces.isEmpty == faces } ?? false }
            }
            switch input["sort"]?.stringValue {
            case "score": photos.sort { (state.result.scores[$0.id]?.total ?? -1) > (state.result.scores[$1.id]?.total ?? -1) }
            case "rating": photos.sort { $0.rating > $1.rating }
            default: break
            }
            let limit = min(max(input["limit"]?.intValue ?? 50, 1), 200)
            return .object(["total_matching": .number(Double(photos.count)),
                            "returned": .number(Double(min(limit, photos.count))),
                            "photos": .array(photos.prefix(limit).map { row($0, state) })])

        case "get_photo_metadata":
            guard let id = input["photo_id"]?.intValue.map(Int64.init), let photo = try catalogue.photo(id: id) else {
                throw ToolError("No photograph with that id.")
            }
            let state = try snapshot()
            var object = row(photo, state).objectValue ?? [:]
            object["path"] = .string(photo.originalPath)
            object["file_size_bytes"] = .int(photo.fileSize)
            if let width = photo.pixelWidth, let height = photo.pixelHeight {
                object["width"] = .number(Double(width))
                object["height"] = .number(Double(height))
            }
            let settings = loadEdit(id).settings
            object["edit"] = .object([
                "adjustments": .object(settings.values.mapValues(JSONValue.number)),
                "profile": .string(settings.profile.rawValue),
                "retouching": .object(settings.retouch.values.mapValues(JSONValue.number)),
                "cropped": .bool(!settings.crop.isFull), "masks": .number(Double(settings.masks.count)),
            ])
            if let score = state.result.scores[id], let analysis = state.analyses[id] {
                object["score_breakdown"] = .object([
                    "sharpness": .number((score.sharpness * 100).rounded()),
                    "exposure": .number((score.exposure * 100).rounded()),
                    "composition": .number((score.composition * 100).rounded()),
                    "expression": score.expression.map { .number(($0 * 100).rounded()) } ?? .null,
                ])
                object["analysis"] = .object([
                    "mean_brightness": .number((analysis.meanLuminance * 1000).rounded() / 1000),
                    "clipped_highlights_fraction": .number((analysis.clippedHighlights * 1000).rounded() / 1000),
                    "clipped_shadows_fraction": .number((analysis.clippedShadows * 1000).rounded() / 1000),
                    "motion_blur_likelihood": .number((analysis.motionBlur * 100).rounded() / 100),
                ])
            }
            return .object(object)

        case "get_image_statistics":
            guard let id = input["photo_id"]?.intValue.map(Int64.init), let photo = try catalogue.photo(id: id) else {
                throw ToolError("No photograph with that id.")
            }
            guard let statistics else { throw ToolError("Image statistics are not available here.") }
            guard let stats = statistics(photo.originalURL) else {
                throw ToolError("The photograph could not be read. Its original file may be missing or offline.")
            }
            func rounded(_ value: Double) -> JSONValue { .number((value * 1000).rounded() / 1000) }
            func color(_ c: RGB) -> JSONValue {
                .object(["r": rounded(Double(c.r)), "g": rounded(Double(c.g)), "b": rounded(Double(c.b))])
            }
            return .object([
                "note": .string("Measured from the unedited original. Values are 0-1, display-encoded sRGB."),
                "mean_brightness": rounded(stats.meanLuma), "contrast_deviation": rounded(stats.lumaDeviation),
                "black_point": rounded(stats.blackPoint), "white_point": rounded(stats.whitePoint),
                "mean_saturation": rounded(stats.meanSaturation),
                "mean_color": color(stats.mean), "shadow_color": color(stats.shadows), "highlight_color": color(stats.highlights),
            ])

        case "find_photos_with_issue":
            guard let name = input["issue"]?.stringValue, let flag = Self.flag(named: name) else {
                throw ToolError("issue must be one of: \(RosinaTools.issues.joined(separator: ", ")).")
            }
            let state = try snapshot()
            let matches = state.photos.filter { state.result.scores[$0.id]?.flags.contains(flag) ?? false }
            let limit = min(max(input["limit"]?.intValue ?? 100, 1), 200)
            return .object([
                "total_matching": .number(Double(matches.count)),
                "not_yet_analysed": .number(Double(state.photos.filter { state.analyses[$0.id] == nil }.count)),
                "photos": .array(matches.prefix(limit).map { row($0, state) }),
            ])

        case "get_culling_recommendations":
            let state = try snapshot()
            let ids: [Int64]
            switch input["kind"]?.stringValue {
            case "best": ids = Recommendations.best(min(max(input["count"]?.intValue ?? 30, 1), 500), in: state.result, overrides: state.overrides)
            case "above_score": ids = Recommendations.above(score: input["score"]?.doubleValue ?? 70, in: state.result, overrides: state.overrides)
            case "best_of_bursts": ids = Recommendations.bestOfEachBurst(in: state.result, overrides: state.overrides)
            default: throw ToolError("kind must be best, above_score or best_of_bursts.")
            }
            let byID = Dictionary(uniqueKeysWithValues: state.photos.map { ($0.id, $0) })
            return .object(["count": .number(Double(ids.count)),
                            "photo_ids": .array(ids.map(JSONValue.int)),
                            "photos": .array(ids.prefix(200).compactMap { byID[$0] }.map { row($0, state) })])

        case "list_adjustments":
            return .object(["adjustments": .array(Adjustments.all.map {
                .object(["id": .string($0.id.rawValue), "name": .string($0.name), "min": .number($0.range.lowerBound),
                         "max": .number($0.range.upperBound), "default": .number($0.defaultValue)])
            })])

        case "list_presets":
            var presets = presetLibrary().all
            if let raw = input["category"]?.stringValue { presets = presets.filter { $0.category.rawValue == raw } }
            return .object(["presets": .array(presets.map {
                .object(["name": .string($0.name), "category": .string($0.category.rawValue),
                         "built_in": .bool($0.isBuiltIn),
                         "adjustments": .object($0.content.values.mapValues(JSONValue.number))])
            })])

        case "select_photos":
            let (found, missing) = try resolve(photoIDs(input))
            guard let onSelectPhotos else { throw ToolError("Selecting photographs is only possible inside the Rosina application.") }
            onSelectPhotos(found.map(\.id))
            var result: [String: JSONValue] = ["selected": .number(Double(found.count))]
            if !missing.isEmpty { result["unknown_photo_ids"] = .array(missing.map(JSONValue.int)) }
            return .object(result)

        case "prepare_export":
            guard let onPrepareExport else { throw ToolError("The export form is only available inside the Rosina application.") }
            onPrepareExport(input)
            return .object(["prepared": .bool(true),
                            "note": .string("The export form is filled in. Nothing is exported until the user presses Export.")])

        case "apply_adjustments":
            let adjustments = try validatedAdjustments(input["adjustments"])
            return try modifyEdits(photoIDs(input), label: "Claude: Adjustments") { settings in
                for (id, value) in adjustments { settings[id] = value }
            }

        case "apply_preset":
            let preset = try preset(named: input["preset"]?.stringValue)
            let strength = min(max(input["strength"]?.doubleValue ?? 1, 0), 1.5)
            return try modifyEdits(photoIDs(input), label: "Claude: Preset \(preset.name)") {
                preset.apply(to: &$0, strength: strength)
            }

        case "apply_retouching":
            guard let object = input["settings"]?.objectValue, !object.isEmpty else {
                throw ToolError("settings must be an object of retouch id to strength.")
            }
            var values: [(RetouchID, Double)] = [], unknown: [String] = []
            for (key, value) in object.sorted(by: { $0.key < $1.key }) {
                guard let descriptor = Retouching.descriptor(RetouchID(key)), let number = value.doubleValue else {
                    unknown.append(key)
                    continue
                }
                values.append((descriptor.id, min(max(number, descriptor.range.lowerBound), descriptor.range.upperBound)))
            }
            guard unknown.isEmpty else { throw ToolError("Unknown retouch settings: \(unknown.joined(separator: ", ")).") }
            return try modifyEdits(photoIDs(input), label: "Claude: Retouching") { settings in
                for (id, value) in values { settings.retouch[id] = value }
            }

        case "create_preset":
            guard let name = input["name"]?.stringValue?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
                throw ToolError("name is required.")
            }
            guard let category = input["category"]?.stringValue.flatMap(PresetCategory.init(rawValue:)) else {
                throw ToolError("Unknown category.")
            }
            let adjustments = try validatedAdjustments(input["adjustments"])
            var library = presetLibrary()
            let values = Dictionary(uniqueKeysWithValues: adjustments.map { ($0.0.rawValue, $0.1) })
            try library.add(Preset(name: name, category: category, content: PresetContent(values: values)))
            return .object(["created": .string(name), "category": .string(category.rawValue)])

        case "set_rating":
            guard let rating = input["rating"]?.intValue, (0...5).contains(rating) else {
                throw ToolError("rating must be a whole number from 0 to 5.")
            }
            let (found, missing) = try resolve(photoIDs(input))
            try catalogue.setRating(rating, forPhotoIDs: found.map(\.id))
            var result: [String: JSONValue] = ["changed": .number(Double(found.count))]
            if !missing.isEmpty { result["unknown_photo_ids"] = .array(missing.map(JSONValue.int)) }
            return .object(result)

        case "set_culling_category":
            guard let category = input["category"]?.stringValue.flatMap(CullCategory.init(rawValue:)) else {
                throw ToolError("category must be one of: \(RosinaTools.categories.joined(separator: ", ")).")
            }
            let (found, missing) = try resolve(photoIDs(input))
            try catalogue.setCullingUserCategory(category.rawValue, forPhotoIDs: found.map(\.id))
            var result: [String: JSONValue] = [
                "changed": .number(Double(found.count)),
                "note": .string("This labels the photographs only. No file was moved or deleted."),
            ]
            if !missing.isEmpty { result["unknown_photo_ids"] = .array(missing.map(JSONValue.int)) }
            return .object(result)

        default:
            throw ToolError("Unknown tool: \(tool)")
        }
    }

    public func describe(tool: String, input: JSONValue) -> String {
        let ids = (input["photo_ids"]?.arrayValue ?? []).compactMap { $0.intValue.map(Int64.init) }
        var names: [String] = []
        for id in ids.prefix(3) {
            if let photo = try? catalogue.photo(id: id) { names.append(photo.fileName) }
        }
        var target = "\(ids.count) photograph\(ids.count == 1 ? "" : "s")"
        if !names.isEmpty { target += " (\(names.joined(separator: ", "))\(ids.count > names.count ? ", …" : ""))" }
        func list(_ object: [String: JSONValue]?) -> String {
            (object ?? [:]).sorted { $0.key < $1.key }.map { key, value in
                let name = Adjustments.descriptor(AdjustmentID(key))?.name ?? Retouching.descriptor(RetouchID(key))?.name ?? key
                return "\(name) \(value.doubleValue.map { String(format: "%+g", $0) } ?? "?")"
            }.joined(separator: ", ")
        }
        var text: String
        switch tool {
        case "apply_adjustments": text = "Apply \(list(input["adjustments"]?.objectValue)) to \(target)."
        case "apply_preset":
            let strength = Int(((input["strength"]?.doubleValue ?? 1) * 100).rounded())
            text = "Apply the preset “\(input["preset"]?.stringValue ?? "?")” at \(strength)% to \(target)."
        case "apply_retouching": text = "Apply retouching (\(list(input["settings"]?.objectValue))) to \(target)."
        case "create_preset":
            text = "Save a new preset “\(input["name"]?.stringValue ?? "?")” in \(input["category"]?.stringValue ?? "?"): \(list(input["adjustments"]?.objectValue))."
        case "set_rating": text = "Set the rating of \(target) to \(input["rating"]?.intValue ?? 0) star(s)."
        case "set_culling_category":
            text = "Move \(target) to the culling category “\(input["category"]?.stringValue ?? "?")”. Nothing is deleted."
        case "select_photos": text = "Select \(target) in Rosina."
        case "prepare_export": text = "Fill in the export form (nothing is exported)."
        default: text = "Run \(tool)."
        }
        if let reason = input["reason"]?.stringValue, !reason.isEmpty { text += " Reason: \(reason)" }
        return text
    }
}

/// The host used by the MCP server. Read tools answer directly; anything that
/// would change Rosina is queued in the catalogue and waits for the user to
/// approve it inside the application. This process never applies a change.
public final class QueueingHost: ToolHost, @unchecked Sendable {
    private let base: AssistantHost
    private let catalogue: Catalogue

    public init(base: AssistantHost, catalogue: Catalogue) {
        self.base = base
        self.catalogue = catalogue
    }

    public func describe(tool: String, input: JSONValue) -> String { base.describe(tool: tool, input: input) }

    public func perform(tool: String, input: JSONValue) throws -> JSONValue {
        guard let definition = RosinaTools.definition(tool) else { throw ToolError("Unknown tool: \(tool)") }
        guard definition.access != .read else { return try base.perform(tool: tool, input: input) }
        let id = try catalogue.enqueueAssistantRequest(tool: tool, input: input.text,
                                                       description: base.describe(tool: tool, input: input))
        return .object([
            "queued": .bool(true), "request_id": .int(id),
            "message": .string("This action has not been applied. It is waiting for the user to approve it in Rosina's Claude panel. Tell the user to open Rosina and approve or decline it."),
        ])
    }
}
