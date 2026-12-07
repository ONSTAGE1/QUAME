import Foundation

/// How much each quality matters to the user, 0...1 each.
public struct CullingWeights: Codable, Equatable, Sendable {
    public var sharpness = 0.4
    public var expression = 0.25
    public var composition = 0.15
    public var exposure = 0.2
    public init() {}
    public init(sharpness: Double, expression: Double, composition: Double, exposure: Double) {
        self.sharpness = sharpness
        self.expression = expression
        self.composition = composition
        self.exposure = exposure
    }
}

public enum CullFlag: String, Codable, CaseIterable, Sendable {
    case outOfFocus, motionBlur, eyesClosed, overexposed, underexposed

    public var displayName: String {
        switch self {
        case .outOfFocus: return "Out of focus"
        case .motionBlur: return "Motion blur"
        case .eyesClosed: return "Closed eyes"
        case .overexposed: return "Overexposed"
        case .underexposed: return "Underexposed"
        }
    }

    /// Flags that make a photograph technically poor.
    public var isTechnicalFailure: Bool { self != .eyesClosed }
}

/// The quality score of one photograph and how it was reached.
public struct ScoreBreakdown: Equatable, Sendable {
    /// Component scores, 0...1. `expression` is `nil` when there are no faces.
    public var sharpness: Double
    public var exposure: Double
    public var composition: Double
    public var expression: Double?
    /// Overall quality, 0...100.
    public var total: Double
    public var flags: [CullFlag]
}

public struct CullingSettings: Codable, Equatable, Sendable {
    /// Frames closer together than this (seconds) belong to one burst.
    public var burstInterval = 1.5
    /// Look-alike frames within this many seconds are grouped as similar.
    public var similarInterval = 60.0
    /// Maximum hash distance (of 64) for frames to count as similar.
    public var similarDistance = 10
    /// Maximum hash distance for frames with no capture time to count as duplicates.
    public var duplicateDistance = 4
    public var selectScore = 72.0
    public var excellentScore = 55.0
    /// Below this sharpness a photograph is out of focus.
    public var minimumSharpness = 0.22
    public init() {}
}

public enum Scoring {
    public static func sharpnessScore(_ analysis: ImageAnalysis) -> Double {
        // For portraits, focus on the face matters more than anywhere else.
        guard let sharpestFace = analysis.faces.map(\.sharpness).max() else { return analysis.sharpness }
        return 0.7 * sharpestFace + 0.3 * analysis.sharpness
    }

    public static func exposureScore(_ analysis: ImageAnalysis) -> Double {
        var score = 1.0
        // Mean brightness: comfortable between 0.25 and 0.65.
        if analysis.meanLuminance < 0.25 { score -= (0.25 - analysis.meanLuminance) / 0.25 * 0.7 }
        if analysis.meanLuminance > 0.65 { score -= (analysis.meanLuminance - 0.65) / 0.35 * 0.7 }
        // Clipping: a little is normal (specular highlights, deep shadow).
        score -= max(analysis.clippedHighlights - 0.01, 0) * 3
        score -= max(analysis.clippedShadows - 0.03, 0) * 1.5
        // Skin should not be very dark or blown out.
        if let face = analysis.faces.max(by: { $0.bounds.area < $1.bounds.area }) {
            if face.meanLuminance < 0.25 { score -= (0.25 - face.meanLuminance) * 1.5 }
            if face.meanLuminance > 0.85 { score -= (face.meanLuminance - 0.85) * 3 }
        }
        return min(max(score, 0), 1)
    }

    /// Expression and facial visibility, or `nil` when there are no faces.
    public static func expressionScore(_ analysis: ImageAnalysis) -> Double? {
        guard !analysis.faces.isEmpty else { return nil }
        var weighted = 0.0, totalWeight = 0.0
        for face in analysis.faces {
            let eyes = face.eyesOpen ?? 0.6
            let quality = face.captureQuality ?? 0.6
            // Faces turned far from the camera are less visible.
            let frontal = 1 - min(abs(face.yaw ?? 0) / 1.2, 1) * 0.5
            let score = (0.55 * eyes + 0.45 * quality) * frontal
            let weight = max(face.bounds.area, 0.0005)      // larger faces matter more
            weighted += score * weight
            totalWeight += weight
        }
        return min(max(weighted / totalWeight, 0), 1)
    }

    public static func compositionScore(_ analysis: ImageAnalysis) -> Double {
        let subject = analysis.faces.max(by: { $0.bounds.area < $1.bounds.area })?.bounds ?? analysis.subjectBounds
        guard let subject else { return 0.6 }       // nothing to judge: neutral
        // Closeness of the subject's centre to the frame centre or a rule-of-thirds point.
        let anchors: [(Double, Double)] = [(0.5, 0.5), (1.0 / 3, 1.0 / 3), (2.0 / 3, 1.0 / 3),
                                           (1.0 / 3, 2.0 / 3), (2.0 / 3, 2.0 / 3), (0.5, 1.0 / 3)]
        let nearest = anchors.map { hypot(subject.midX - $0.0, subject.midY - $0.1) }.min() ?? 0
        var score = 1 - min(nearest / 0.35, 1) * 0.6
        // A subject touching the frame edge is probably cut off.
        let margin = 0.01
        if subject.x < margin || subject.y < margin
            || subject.x + subject.width > 1 - margin || subject.y + subject.height > 1 - margin {
            score -= 0.3
        }
        return min(max(score, 0), 1)
    }

    public static func flags(_ analysis: ImageAnalysis, settings: CullingSettings = CullingSettings()) -> [CullFlag] {
        var flags: [CullFlag] = []
        let sharpness = sharpnessScore(analysis)
        if analysis.motionBlur > 0.5 && sharpness < 0.45 {
            flags.append(.motionBlur)
        } else if sharpness < settings.minimumSharpness {
            flags.append(.outOfFocus)
        }
        let located = analysis.faces.compactMap(\.eyesOpen)
        if !located.isEmpty, located.contains(where: { $0 < 0.3 }) { flags.append(.eyesClosed) }
        if analysis.clippedHighlights > 0.3 || analysis.meanLuminance > 0.9 { flags.append(.overexposed) }
        if analysis.meanLuminance < 0.05 || analysis.clippedShadows > 0.7 { flags.append(.underexposed) }
        return flags
    }

    /// The overall score. Weights are renormalised over the components that
    /// apply, so a photograph without faces is not penalised for expression.
    public static func score(_ analysis: ImageAnalysis, weights: CullingWeights,
                             settings: CullingSettings = CullingSettings()) -> ScoreBreakdown {
        let sharpness = sharpnessScore(analysis)
        let exposure = exposureScore(analysis)
        let composition = compositionScore(analysis)
        let expression = expressionScore(analysis)
        var components: [(Double, Double)] = [
            (sharpness, max(weights.sharpness, 0)), (exposure, max(weights.exposure, 0)),
            (composition, max(weights.composition, 0)),
        ]
        if let expression { components.append((expression, max(weights.expression, 0))) }
        let totalWeight = components.reduce(0) { $0 + $1.1 }
        let total = totalWeight > 0
            ? components.reduce(0) { $0 + $1.0 * $1.1 } / totalWeight
            : components.reduce(0) { $0 + $1.0 } / Double(components.count)
        return ScoreBreakdown(sharpness: sharpness, exposure: exposure, composition: composition,
                              expression: expression, total: total * 100, flags: flags(analysis, settings: settings))
    }
}

public enum CullCategory: String, Codable, CaseIterable, Sendable {
    case select, excellent, review, duplicate, reject

    public var displayName: String {
        switch self {
        case .select: return "Rosina Select"
        case .excellent: return "Excellent"
        case .review: return "Review"
        case .duplicate: return "Duplicates"
        case .reject: return "Reject"
        }
    }
}

public struct CullInput: Sendable {
    public var id: Int64
    public var captureDate: Date?
    public var analysis: ImageAnalysis
    public init(id: Int64, captureDate: Date?, analysis: ImageAnalysis) {
        self.id = id
        self.captureDate = captureDate
        self.analysis = analysis
    }
}

public struct CullGroup: Identifiable, Equatable, Sendable {
    public var id: Int
    /// Members ordered best first.
    public var members: [Int64]
    /// `true` when every frame followed the previous one within the burst interval.
    public var isBurst: Bool
    public var best: Int64? { members.first }
}

public struct CullingResult: Sendable {
    public var scores: [Int64: ScoreBreakdown] = [:]
    public var categories: [Int64: CullCategory] = [:]
    public var groups: [CullGroup] = []
    public var groupIndex: [Int64: Int] = [:]
    public init() {}

    public func group(of id: Int64) -> CullGroup? {
        groupIndex[id].map { groups[$0] }
    }
}

public enum Culling {
    /// Groups, scores and categorises a set of analysed photographs.
    public static func evaluate(_ inputs: [CullInput], weights: CullingWeights,
                                settings: CullingSettings = CullingSettings()) -> CullingResult {
        var result = CullingResult()
        for input in inputs {
            result.scores[input.id] = Scoring.score(input.analysis, weights: weights, settings: settings)
        }
        func total(_ id: Int64) -> Double { result.scores[id]?.total ?? 0 }
        func isTechnicalFailure(_ id: Int64) -> Bool {
            result.scores[id]?.flags.contains(where: \.isTechnicalFailure) ?? false
        }
        func standalone(_ id: Int64) -> CullCategory {
            if isTechnicalFailure(id) { return .reject }
            // Closed eyes always need a human decision.
            if result.scores[id]?.flags.contains(.eyesClosed) ?? false { return .review }
            if total(id) >= settings.selectScore { return .select }
            if total(id) >= settings.excellentScore { return .excellent }
            return .review
        }

        // Order by capture time (undated frames last, in the given order).
        let ordered = inputs.enumerated().sorted { a, b in
            switch (a.element.captureDate, b.element.captureDate) {
            case let (x?, y?): return x == y ? a.offset < b.offset : x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)

        // Link each frame to the previous one when they belong together.
        var runs: [(members: [Int64], isBurst: Bool)] = []
        for (index, input) in ordered.enumerated() {
            var linked = false, burstLink = false
            if index > 0 {
                let previous = ordered[index - 1]
                let distance = PixelAnalysis.hammingDistance(previous.analysis.hash, input.analysis.hash)
                if let a = previous.captureDate, let b = input.captureDate {
                    let gap = b.timeIntervalSince(a)
                    burstLink = gap <= settings.burstInterval
                    linked = burstLink || (gap <= settings.similarInterval && distance <= settings.similarDistance)
                } else if previous.captureDate == nil && input.captureDate == nil {
                    linked = distance <= settings.duplicateDistance
                }
            }
            if linked {
                runs[runs.count - 1].members.append(input.id)
                if !burstLink { runs[runs.count - 1].isBurst = false }
            } else {
                runs.append(([input.id], true))
            }
        }

        for run in runs {
            guard run.members.count > 1 else {
                result.categories[run.members[0]] = standalone(run.members[0])
                continue
            }
            // Best first: usable frames before failures, then by score.
            let ranked = run.members.sorted { a, b in
                let failA = isTechnicalFailure(a), failB = isTechnicalFailure(b)
                if failA != failB { return !failA }
                return total(a) == total(b) ? a < b : total(a) > total(b)
            }
            let groupID = result.groups.count
            result.groups.append(CullGroup(id: groupID, members: ranked, isBurst: run.isBurst))
            for (rank, id) in ranked.enumerated() {
                result.groupIndex[id] = groupID
                if isTechnicalFailure(id) {
                    result.categories[id] = .reject
                } else if rank == 0 {
                    // The strongest frame of a group is the recommendation,
                    // provided it is good enough to keep at all.
                    let own = standalone(id)
                    result.categories[id] = own == .excellent ? .select : own
                } else {
                    result.categories[id] = .duplicate
                }
            }
        }
        return result
    }
}

/// Automatic selection recommendations. Each returns photograph IDs, best
/// first. Rejected photographs are never recommended.
public enum Recommendations {
    private static func candidates(_ result: CullingResult, overrides: [Int64: CullCategory]) -> [Int64] {
        result.scores.keys
            .filter { (overrides[$0] ?? result.categories[$0]) != .reject }
            .sorted { a, b in
                let x = result.scores[a]?.total ?? 0, y = result.scores[b]?.total ?? 0
                return x == y ? a < b : x > y
            }
    }

    /// The best `count` photographs. One frame per group is preferred, so the
    /// selection is not filled with near-identical frames.
    public static func best(_ count: Int, in result: CullingResult, overrides: [Int64: CullCategory] = [:]) -> [Int64] {
        let ranked = candidates(result, overrides: overrides)
        var chosen: [Int64] = [], usedGroups = Set<Int>(), held: [Int64] = []
        for id in ranked {
            if let group = result.groupIndex[id] {
                if usedGroups.insert(group).inserted { chosen.append(id) } else { held.append(id) }
            } else {
                chosen.append(id)
            }
        }
        return Array((chosen + held).prefix(max(count, 0)))
    }

    public static func above(score: Double, in result: CullingResult, overrides: [Int64: CullCategory] = [:]) -> [Int64] {
        candidates(result, overrides: overrides).filter { (result.scores[$0]?.total ?? 0) >= score }
    }

    /// The best usable frame of every burst sequence.
    public static func bestOfEachBurst(in result: CullingResult, overrides: [Int64: CullCategory] = [:]) -> [Int64] {
        result.groups.filter(\.isBurst).compactMap { group in
            group.members.first { (overrides[$0] ?? result.categories[$0]) != .reject }
        }
    }
}
