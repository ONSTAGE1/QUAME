import SwiftUI
import AppKit

@main
struct QUAMEApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var library = LibraryViewModel()
    @StateObject private var develop = DevelopViewModel()
    @StateObject private var export = ExportViewModel()
    @StateObject private var culling = CullingViewModel()
    @StateObject private var presets = PresetsViewModel()
    @StateObject private var claude = ClaudeViewModel()

    var body: some Scene {
        WindowGroup("QUAME") {
            RootView()
                .environmentObject(appState)
                .environmentObject(library)
                .environmentObject(develop)
                .environmentObject(export)
                .environmentObject(culling)
                .environmentObject(presets)
                .environmentObject(claude)
                .frame(minWidth: 1100, minHeight: 680)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Photographs…") {
                    appState.workspace = .library
                    library.presentImportPanel()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Edit") { develop.undo() }
                    .keyboardShortcut("z", modifiers: [.command])
                    .disabled(!appState.workspace.editsPhotographs || !develop.canUndo)
                Button("Redo Edit") { develop.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!appState.workspace.editsPhotographs || !develop.canRedo)
            }
            CommandGroup(after: .toolbar) {
                Button("Grid View") { library.viewMode = .grid }
                    .keyboardShortcut("g", modifiers: [.command])
                Button("Loupe View") { library.openLoupe() }
                    .keyboardShortcut("e", modifiers: [.command])
                Divider()
                Button("Show/Hide Side Panels (Tab)") { appState.toggleSidePanels() }
                Button("Show/Hide Left Panel (F7)") { appState.showLeftPanel.toggle() }
                Button("Show/Hide Right Panel (F8)") { appState.showRightPanel.toggle() }
                Button("Show/Hide Filmstrip (F6)") { appState.showFilmstrip.toggle() }
                Divider()
                Button("Zoom In") { NotificationCenter.default.post(name: .quameZoomIn, object: nil) }
                    .keyboardShortcut("=", modifiers: [.command])
                Button("Zoom Out") { NotificationCenter.default.post(name: .quameZoomOut, object: nil) }
                    .keyboardShortcut("-", modifiers: [.command])
                Button("Zoom to Fit") { NotificationCenter.default.post(name: .quameZoomFit, object: nil) }
                    .keyboardShortcut("0", modifiers: [.command])
                Button("Zoom to 100%") { NotificationCenter.default.post(name: .quameZoomActual, object: nil) }
                    .keyboardShortcut("1", modifiers: [.command, .option])
                Divider()
            }
        }
    }
}

extension Notification.Name {
    static let quameZoomIn = Notification.Name("quame.zoom.in")
    static let quameZoomOut = Notification.Name("quame.zoom.out")
    static let quameZoomFit = Notification.Name("quame.zoom.fit")
    static let quameZoomActual = Notification.Name("quame.zoom.actual")
}
