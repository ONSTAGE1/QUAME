import SwiftUI
import RosinaPlugins
import AppKit

@main
struct RosinaApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var library = LibraryViewModel()
    @StateObject private var develop = DevelopViewModel()
    @StateObject private var export = ExportViewModel()
    @StateObject private var culling = CullingViewModel()
    @StateObject private var presets = PresetsViewModel()
    @StateObject private var claude = ClaudeViewModel()
    @StateObject private var plugins = PluginsViewModel()

    var body: some Scene {
        WindowGroup("Rosina") {
            RootView()
                .environmentObject(appState)
                .environmentObject(library)
                .environmentObject(develop)
                .environmentObject(export)
                .environmentObject(culling)
                .environmentObject(presets)
                .environmentObject(claude)
                .environmentObject(plugins)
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
            CommandMenu("Photo") {
                Menu("Edit In") {
                    ForEach(Array(plugins.editors.enumerated()), id: \.element.id) { index, editor in
                        if index == 0 {
                            Button(editor.name) { editIn(editor) }
                                .keyboardShortcut("e", modifiers: [.command, .option])
                        } else {
                            Button(editor.name) { editIn(editor) }
                        }
                    }
                }
                .disabled(!plugins.isEnabled("edit-in") || plugins.editors.isEmpty)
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
                Button("Zoom In") { NotificationCenter.default.post(name: .rosinaZoomIn, object: nil) }
                    .keyboardShortcut("=", modifiers: [.command])
                Button("Zoom Out") { NotificationCenter.default.post(name: .rosinaZoomOut, object: nil) }
                    .keyboardShortcut("-", modifiers: [.command])
                Button("Zoom to Fit") { NotificationCenter.default.post(name: .rosinaZoomFit, object: nil) }
                    .keyboardShortcut("0", modifiers: [.command])
                Button("Zoom to 100%") { NotificationCenter.default.post(name: .rosinaZoomActual, object: nil) }
                    .keyboardShortcut("1", modifiers: [.command, .option])
                Divider()
            }
        }
    }
}

extension RosinaApp {
    /// Sends the selected photographs (or the focused one) to an external editor.
    @MainActor
    fileprivate func editIn(_ editor: ExternalEditor) {
        var photos = library.selectedPhotos
        if photos.isEmpty, let focused = library.focusedPhoto { photos = [focused] }
        plugins.editIn(editor, photos: photos, library: library, engine: develop.engine)
    }
}

extension Notification.Name {
    static let rosinaZoomIn = Notification.Name("rosina.zoom.in")
    static let rosinaZoomOut = Notification.Name("rosina.zoom.out")
    static let rosinaZoomFit = Notification.Name("rosina.zoom.fit")
    static let rosinaZoomActual = Notification.Name("rosina.zoom.actual")
}
