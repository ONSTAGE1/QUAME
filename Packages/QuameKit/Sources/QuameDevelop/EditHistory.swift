import Foundation

/// One entry in a photograph's editing history.
public struct HistoryStep: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var label: String
    public var settings: EditSettings
    public var date: Date

    public init(label: String, settings: EditSettings, date: Date = Date()) {
        self.id = UUID()
        self.label = label
        self.settings = settings
        self.date = date
    }
}

/// A linear editing history with undo, redo and jumping to any earlier step.
/// Step 0 is always the unedited photograph.
public struct EditHistory: Codable, Equatable, Sendable {
    public static let maximumSteps = 300

    public private(set) var steps: [HistoryStep]
    public private(set) var currentIndex: Int

    public init() {
        steps = [HistoryStep(label: "Original", settings: EditSettings())]
        currentIndex = 0
    }

    public var current: EditSettings { steps[currentIndex].settings }
    public var canUndo: Bool { currentIndex > 0 }
    public var canRedo: Bool { currentIndex < steps.count - 1 }

    /// Records a new state. Any undone steps after the current one are discarded.
    /// Returns `false` when the settings are unchanged and nothing was recorded.
    @discardableResult
    public mutating func record(_ label: String, _ settings: EditSettings, date: Date = Date()) -> Bool {
        guard settings != current else { return false }
        steps.removeSubrange((currentIndex + 1)...)
        steps.append(HistoryStep(label: label, settings: settings, date: date))
        if steps.count > Self.maximumSteps {
            // Keep the "Original" step and drop the oldest edits.
            steps.removeSubrange(1...(steps.count - Self.maximumSteps))
        }
        currentIndex = steps.count - 1
        return true
    }

    @discardableResult
    public mutating func undo() -> EditSettings? {
        guard canUndo else { return nil }
        currentIndex -= 1
        return current
    }

    @discardableResult
    public mutating func redo() -> EditSettings? {
        guard canRedo else { return nil }
        currentIndex += 1
        return current
    }

    @discardableResult
    public mutating func jump(to index: Int) -> EditSettings? {
        guard steps.indices.contains(index) else { return nil }
        currentIndex = index
        return current
    }
}
