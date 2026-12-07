import Foundation

/// One condition of a smart collection.
public struct SmartRule: Codable, Equatable, Sendable, Identifiable {
    public enum Field: String, Codable, CaseIterable, Sendable {
        case rating, flag, colorLabel, keyword, fileName, folder, camera, lens, title, isRaw, edited, captureDate

        public var displayName: String {
            switch self {
            case .rating: return "Rating"
            case .flag: return "Flag"
            case .colorLabel: return "Colour Label"
            case .keyword: return "Keyword"
            case .fileName: return "File Name"
            case .folder: return "Folder"
            case .camera: return "Camera"
            case .lens: return "Lens"
            case .title: return "Title or Caption"
            case .isRaw: return "File Is RAW"
            case .edited: return "Has Edits"
            case .captureDate: return "Capture Date"
            }
        }

        /// The operators that make sense for this field; the first is the default.
        public var operators: [Operator] {
            switch self {
            case .rating: return [.atLeast, .atMost, .equals]
            case .flag, .colorLabel: return [.equals, .notEquals]
            case .keyword, .fileName, .folder, .camera, .lens, .title: return [.contains, .doesNotContain, .equals]
            case .isRaw, .edited: return [.isTrue, .isFalse]
            case .captureDate: return [.inLastDays, .after, .before]
            }
        }
    }

    public enum Operator: String, Codable, CaseIterable, Sendable {
        case equals, notEquals, atLeast, atMost, contains, doesNotContain, isTrue, isFalse, inLastDays, before, after

        public var displayName: String {
            switch self {
            case .equals: return "is"
            case .notEquals: return "is not"
            case .atLeast: return "is at least"
            case .atMost: return "is at most"
            case .contains: return "contains"
            case .doesNotContain: return "doesn't contain"
            case .isTrue: return "yes"
            case .isFalse: return "no"
            case .inLastDays: return "is in the last (days)"
            case .before: return "is before (yyyy-mm-dd)"
            case .after: return "is after (yyyy-mm-dd)"
            }
        }
    }

    public var id = UUID()
    public var field: Field
    public var op: Operator
    /// The value, as typed: a number, a word ("picked", "red"), text, or a date (yyyy-mm-dd).
    public var value: String

    public init(field: Field, op: Operator? = nil, value: String = "") {
        self.field = field
        self.op = op ?? field.operators[0]
        self.value = value
    }

    private static func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    func matches(_ photo: PhotoRecord, keywords: Set<String>, edited: Bool, now: Date, calendar: Calendar) -> Bool {
        let wanted = value.trimmingCharacters(in: .whitespacesAndNewlines)
        func text(_ candidate: String?) -> Bool {
            let haystack = (candidate ?? "").lowercased(), needle = wanted.lowercased()
            switch op {
            case .equals: return haystack == needle
            case .doesNotContain: return needle.isEmpty || !haystack.contains(needle)
            default: return needle.isEmpty || haystack.contains(needle)
            }
        }
        switch field {
        case .rating:
            guard let target = Int(wanted) else { return false }
            switch op {
            case .atMost: return photo.rating <= target
            case .equals: return photo.rating == target
            default: return photo.rating >= target
            }
        case .flag:
            let flag: PhotoFlag? = ["picked": .picked, "pick": .picked, "rejected": .rejected, "reject": .rejected,
                                    "unflagged": PhotoFlag.none, "none": PhotoFlag.none][wanted.lowercased()]
            guard let flag else { return false }
            return op == .notEquals ? photo.flag != flag : photo.flag == flag
        case .colorLabel:
            guard let label = ColorLabel.allCases.first(where: { $0.displayName.lowercased() == wanted.lowercased() })
            else { return false }
            return op == .notEquals ? photo.colorLabel != label : photo.colorLabel == label
        case .keyword:
            let needle = wanted.lowercased()
            let lowered = keywords.map { $0.lowercased() }
            switch op {
            case .equals: return lowered.contains(needle)
            case .doesNotContain: return needle.isEmpty || !lowered.contains { $0.contains(needle) }
            default: return needle.isEmpty || lowered.contains { $0.contains(needle) }
            }
        case .fileName: return text(photo.fileName)
        case .folder: return text(photo.folderPath)
        case .camera: return text([photo.cameraMake, photo.cameraModel].compactMap { $0 }.joined(separator: " "))
        case .lens: return text(photo.lensModel)
        case .title:
            if op == .doesNotContain { return text(photo.title) && text(photo.caption) }
            return text(photo.title) || text(photo.caption)
        case .isRaw: return op == .isFalse ? !photo.isRaw : photo.isRaw
        case .edited: return op == .isFalse ? !edited : edited
        case .captureDate:
            guard let captured = photo.captureDate else { return false }
            switch op {
            case .inLastDays:
                guard let days = Int(wanted), days >= 0,
                      let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) else { return false }
                return captured >= start && captured <= now
            case .before:
                guard let day = Self.dayFormatter().date(from: wanted) else { return false }
                return captured < calendar.startOfDay(for: day)
            default:
                guard let day = Self.dayFormatter().date(from: wanted),
                      let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) else { return false }
                return captured >= next
            }
        }
    }
}

/// A collection whose contents are worked out from rules, so it stays up to date.
public struct SmartCollection: Codable, Equatable, Sendable {
    /// `true`: every rule must match. `false`: any rule.
    public var matchAll = true
    public var rules: [SmartRule] = []

    public init(matchAll: Bool = true, rules: [SmartRule] = []) {
        self.matchAll = matchAll
        self.rules = rules
    }

    /// With no rules, every photograph matches.
    public func matches(_ photo: PhotoRecord, keywords: Set<String> = [], edited: Bool = false,
                        now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !rules.isEmpty else { return true }
        let results = rules.lazy.map { $0.matches(photo, keywords: keywords, edited: edited, now: now, calendar: calendar) }
        return matchAll ? results.allSatisfy { $0 } : results.contains(true)
    }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data) -> SmartCollection? {
        try? JSONDecoder().decode(SmartCollection.self, from: data)
    }
}
