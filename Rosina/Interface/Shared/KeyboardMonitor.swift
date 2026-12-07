import AppKit

/// Delivers unmodified key presses to a handler, except while the user is
/// typing in a text field. Used for the photographer's single-key shortcuts
/// (ratings, labels, navigation).
@MainActor
final class KeyboardMonitor {
    private var monitor: Any?

    nonisolated init() {}

    /// - Parameter handler: Return `true` when the key was handled.
    func start(handler: @escaping @MainActor (NSEvent) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if NSApp.keyWindow?.firstResponder is NSText { return event }
            if NSApp.keyWindow?.attachedSheet != nil { return event }
            let blocked: NSEvent.ModifierFlags = [.command, .control, .option]
            if !event.modifierFlags.intersection(blocked).isEmpty { return event }
            return handler(event) ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
