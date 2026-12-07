import SwiftUI
import AppKit
import RosinaCatalogue
import RosinaCulling

/// State and actions for Assisted Culling. Analysis runs on this Mac only.
/// Rosina recommends; the photographer decides. Nothing is ever deleted.
@MainActor
final class CullingViewModel: ObservableObject {
    struct Progress {
        var completed: Int
        var total: Int
    }

    /// The category list shown in the workspace. `nil` means "not analysed yet".
    enum Filter: Hashable {
        case all
        case category(CullCategory)
        case unanalysed
    }

    @Published var weights = CullingWeights() { didSet { if weights != oldValue { persistWeights(); recompute() } } }
    @Published var filter: Filter = .category(.select)
    @Published private(set) var result = CullingResult()
    @Published private(set) var overrides: [Int64: CullCategory] = [:]
    @Published private(set) var progress: Progress?
    @Published private(set) var failedIDs: Set<Int64> = []
    @Published var scoreThreshold = 70.0
    @Published private(set) var lastRecommendation: String?

    private var analyses: [Int64: ImageAnalysis] = [:]
    private var scope: [PhotoRecord] = []
    private var catalogue: Catalogue?
    private var analysisTask: Task<Void, Never>?
    private let weightsKey = "rosina.culling.weights"
    private var didLoad = false

    init() {
        if let data = UserDefaults.standard.data(forKey: weightsKey),
           let saved = try? JSONDecoder().decode(CullingWeights.self, from: data) {
            weights = saved
        }
    }

    private func persistWeights() {
        if let data = try? JSONEncoder().encode(weights) {
            UserDefaults.standard.set(data, forKey: weightsKey)
        }
    }

    // MARK: Scope and stored state

    /// Loads stored analyses and decisions (once) and sets the photographs being culled.
    func setScope(_ photos: [PhotoRecord], catalogue: Catalogue?) {
        self.catalogue = catalogue
        if !didLoad, let catalogue {
            didLoad = true
            let decoder = JSONDecoder()
            for (id, data) in (try? catalogue.cullingAnalyses()) ?? [:] {
                if let analysis = try? decoder.decode(ImageAnalysis.self, from: data),
                   analysis.version == ImageAnalysis.currentVersion {
                    analyses[id] = analysis
                }
            }
            for (id, raw) in (try? catalogue.cullingUserCategories()) ?? [:] {
                if let category = CullCategory(rawValue: raw) { overrides[id] = category }
            }
        }
        scope = photos
        recompute()
    }

    /// Re-reads the photographer's decisions after they were changed in the catalogue.
    func reloadDecisions(scope photos: [PhotoRecord]) {
        guard let catalogue else { return }
        var fresh: [Int64: CullCategory] = [:]
        for (id, raw) in (try? catalogue.cullingUserCategories()) ?? [:] {
            if let category = CullCategory(rawValue: raw) { fresh[id] = category }
        }
        overrides = fresh
        scope = photos
        recompute()
    }

    private func recompute() {
        let inputs = scope.compactMap { photo -> CullInput? in
            analyses[photo.id].map { CullInput(id: photo.id, captureDate: photo.captureDate, analysis: $0) }
        }
        result = Culling.evaluate(inputs, weights: weights)
    }

    // MARK: Derived state

    func isAnalysed(_ id: Int64) -> Bool { analyses[id] != nil }
    func analysis(for id: Int64) -> ImageAnalysis? { analyses[id] }
    func score(for id: Int64) -> ScoreBreakdown? { result.scores[id] }

    /// The category in effect: the photographer's decision if there is one,
    /// otherwise Rosina's recommendation.
    func category(for id: Int64) -> CullCategory? { overrides[id] ?? result.categories[id] }
    func recommendedCategory(for id: Int64) -> CullCategory? { result.categories[id] }
    func isOverridden(_ id: Int64) -> Bool { overrides[id] != nil }

    var unanalysedCount: Int { scope.filter { analyses[$0.id] == nil }.count }

    func count(_ category: CullCategory) -> Int {
        scope.filter { self.category(for: $0.id) == category }.count
    }

    /// Photographs for the chosen filter: groups kept together, best first.
    var visiblePhotos: [PhotoRecord] {
        let filtered = scope.filter { photo in
            switch filter {
            case .all: return true
            case .unanalysed: return analyses[photo.id] == nil
            case .category(let category): return self.category(for: photo.id) == category
            }
        }
        if case .unanalysed = filter { return filtered }
        return filtered.sorted { a, b in
            let x = result.scores[a.id]?.total ?? -1, y = result.scores[b.id]?.total ?? -1
            return x == y ? a.id < b.id : x > y
        }
    }

    // MARK: Analysis

    /// Analyses photographs that have not been analysed yet (or all, when forced).
    func analyze(_ photos: [PhotoRecord], force: Bool = false) {
        guard analysisTask == nil else { return }
        let pending = photos.filter { force || analyses[$0.id] == nil }
        guard !pending.isEmpty else { return }
        progress = Progress(completed: 0, total: pending.count)
        failedIDs.subtract(pending.map(\.id))

        analysisTask = Task { [weak self] in
            let analyzer = CullingAnalyzer()
            let concurrency = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
            var next = 0
            await withTaskGroup(of: (Int64, ImageAnalysis?).self) { group in
                while next < min(concurrency, pending.count) {
                    let photo = pending[next]
                    next += 1
                    group.addTask(priority: .utility) { (photo.id, analyzer.analyze(url: photo.originalURL)) }
                }
                for await (id, analysis) in group {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    await self?.record(id, analysis)
                    if next < pending.count {
                        let photo = pending[next]
                        next += 1
                        group.addTask(priority: .utility) { (photo.id, analyzer.analyze(url: photo.originalURL)) }
                    }
                }
            }
            await self?.finishAnalysis()
        }
    }

    private func record(_ id: Int64, _ analysis: ImageAnalysis?) {
        if let analysis {
            analyses[id] = analysis
            if let data = try? JSONEncoder().encode(analysis) {
                try? catalogue?.saveCullingAnalysis(photoID: id, analysis: data)
            }
        } else {
            failedIDs.insert(id)
        }
        if var current = progress {
            current.completed += 1
            progress = current
            // Refresh the results periodically so they fill in as analysis runs.
            if current.completed % 12 == 0 { recompute() }
        }
    }

    private func finishAnalysis() {
        analysisTask = nil
        progress = nil
        recompute()
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
    }

    // MARK: The photographer's decisions

    /// Sets (or with `nil` clears) the photographer's own category.
    func setCategory(_ category: CullCategory?, for ids: [Int64]) {
        guard !ids.isEmpty else { return }
        for id in ids {
            if let category { overrides[id] = category } else { overrides.removeValue(forKey: id) }
        }
        try? catalogue?.setCullingUserCategory(category?.rawValue, forPhotoIDs: ids)
    }

    // MARK: Recommendations

    func recommendBest(_ count: Int) -> [Int64] {
        let ids = Recommendations.best(count, in: result, overrides: overrides)
        lastRecommendation = "Best \(count): \(ids.count) photograph\(ids.count == 1 ? "" : "s") selected"
        return ids
    }

    func recommendAboveThreshold() -> [Int64] {
        let ids = Recommendations.above(score: scoreThreshold, in: result, overrides: overrides)
        lastRecommendation = "Score \(Int(scoreThreshold))+: \(ids.count) photograph\(ids.count == 1 ? "" : "s") selected"
        return ids
    }

    func recommendBestOfBursts() -> [Int64] {
        let ids = Recommendations.bestOfEachBurst(in: result, overrides: overrides)
        lastRecommendation = "Best of each burst: \(ids.count) photograph\(ids.count == 1 ? "" : "s") selected"
        return ids
    }
}
