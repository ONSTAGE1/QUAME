import SwiftUI
import AppKit

/// The main window: module bar, the active module between collapsible side
/// panels, and a status line.
struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var culling: CullingViewModel
    @EnvironmentObject private var plugins: PluginsViewModel
    @State private var keyboard = KeyboardMonitor()

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            Rectangle().fill(Theme.divider).frame(height: 1)
            HStack(spacing: 0) {
                if appState.workspace.hasSidePanels {
                    PanelEdgeToggle(edge: .leading, isShown: $appState.showLeftPanel)
                }
                workspaceContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if appState.workspace.hasSidePanels {
                    PanelEdgeToggle(edge: .trailing, isShown: $appState.showRightPanel)
                }
                if appState.showClaude && plugins.isEnabled("claude") {
                    Rectangle().fill(Theme.divider).frame(width: 1)
                    ClaudePanelView()
                        .frame(width: 340)
                }
            }
            StatusBar()
        }
        .background(Theme.background)
        .tint(Theme.textSecondary)
        .sheet(item: $appState.settingsSheet) { mode in
            SettingsGroupsSheet(mode: mode)
        }
        .onAppear {
            // A newly imported session is analysed automatically, on this Mac.
            library.onPhotosImported = { photos in
                culling.setScope(library.photos, catalogue: library.catalogue)
                culling.analyze(photos)
            }
            keyboard.start { event in
                // Panel shortcuts work in every module.
                switch event.keyCode {
                case 48 where !event.modifierFlags.contains(.shift):           // Tab
                    appState.toggleSidePanels(); return true
                case 98: appState.showLeftPanel.toggle(); return true         // F7
                case 100: appState.showRightPanel.toggle(); return true       // F8
                case 97: appState.showFilmstrip.toggle(); return true         // F6
                default: break
                }
                switch appState.workspace {
                case .library:
                    return library.handleKey(event)
                case .develop:
                    if develop.handleKey(event) { return true }
                    // Arrow keys step through the filmstrip.
                    if event.keyCode == 123 { library.moveFocus(by: -1); return true }
                    if event.keyCode == 124 { library.moveFocus(by: 1); return true }
                    return false
                case .portrait, .hair, .fabric, .magic:
                    if event.keyCode == 123 { library.moveFocus(by: -1); return true }
                    if event.keyCode == 124 { library.moveFocus(by: 1); return true }
                    if event.charactersIgnoringModifiers == "\\" { develop.showBefore.toggle(); return true }
                    return false
                case .culling:
                    if event.keyCode == 123 || event.keyCode == 126 { moveCullingFocus(by: -1); return true }
                    if event.keyCode == 124 || event.keyCode == 125 { moveCullingFocus(by: 1); return true }
                    let targets = library.selection.isEmpty ? (library.focusedID.map { [$0] } ?? []) : Array(library.selection)
                    switch event.charactersIgnoringModifiers?.lowercased() {
                    case "p": culling.setCategory(.select, for: targets); return true
                    case "x": culling.setCategory(.reject, for: targets); return true
                    case "u": culling.setCategory(nil, for: targets); return true
                    default: return false
                    }
                default:
                    return false
                }
            }
        }
        .onDisappear { keyboard.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Pick up changes saved by another app (Edit In).
            Task {
                let changed = await library.refreshChangedFiles()
                if let current = develop.photo?.id, changed.contains(current) { develop.reloadFromCatalogue() }
            }
        }
    }

    /// Moves through the photographs shown in the culling grid.
    private func moveCullingFocus(by offset: Int) {
        let visible = culling.visiblePhotos
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.id == library.focusedID } ?? 0
        library.select(visible[min(visible.count - 1, max(0, current + offset))])
    }

    @ViewBuilder
    private var workspaceContent: some View {
        switch appState.workspace {
        case .library:
            LibraryWorkspaceView()
        case .develop:
            DevelopWorkspaceView()
        case .culling:
            CullingWorkspaceView()
        case .portrait:
            RetouchWorkspaceView(kind: .portrait)
        case .hair:
            RetouchWorkspaceView(kind: .hair)
        case .fabric:
            RetouchWorkspaceView(kind: .fabric)
        case .magic:
            RetouchWorkspaceView(kind: .magic)
        case .map:
            MapWorkspaceView()
        case .book:
            BookWorkspaceView()
        case .slideshow:
            SlideshowWorkspaceView()
        case .print:
            PrintWorkspaceView()
        case .web:
            WebWorkspaceView()
        case .presets:
            PresetsWorkspaceView()
        case .export:
            ExportWorkspaceView()
        case .settings:
            SettingsWorkspaceView()
        default:
            PlannedWorkspaceView(workspace: appState.workspace)
        }
    }
}

/// The module bar: Rosina's name on the left, the module picker on the right.
struct TopBar: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var plugins: PluginsViewModel
    @EnvironmentObject private var library: LibraryViewModel
    @State private var hovered: Workspace?

    private let modules = Workspace.allCases.filter { $0 != .settings }

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Rosina")
                    .font(.system(size: 21, weight: .light))
                    .tracking(4)
                    .foregroundStyle(Theme.textSecondary)
                activity
            }
            Spacer(minLength: 20)
            ViewThatFits(in: .horizontal) {
                moduleRow(fontSize: 15)
                moduleRow(fontSize: 13)
                moduleRow(fontSize: 11)
                compactModules
            }
            HStack(spacing: 12) {
                if plugins.isEnabled("claude") {
                    iconButton("sparkles", isOn: appState.showClaude, help: "Claude assistant (optional)") {
                        appState.showClaude.toggle()
                    }
                }
                iconButton("gearshape", isOn: appState.workspace == .settings, help: "Settings") {
                    appState.workspace = .settings
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
        .background(Theme.chrome)
    }

    /// Import progress, under the name, while an import runs.
    @ViewBuilder
    private var activity: some View {
        if let status = library.importStatus {
            HStack(spacing: 6) {
                ProgressView(value: Double(status.completed), total: Double(max(status.total, 1)))
                    .progressViewStyle(.linear)
                    .tint(Theme.textSecondary)
                    .frame(width: 90)
                Text(status.total > 0 ? "Importing \(status.completed) of \(status.total)" : "Scanning…")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                Button("Cancel") { library.cancelImport() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func moduleRow(fontSize: CGFloat) -> some View {
        HStack(spacing: fontSize * 0.55) {
            ForEach(Array(modules.enumerated()), id: \.element) { index, module in
                if index > 0 {
                    Text("|")
                        .font(.system(size: fontSize, weight: .light))
                        .foregroundStyle(Theme.textTertiary.opacity(0.6))
                }
                let isActive = appState.workspace == module
                Text(module.moduleName)
                    .font(.system(size: fontSize, weight: isActive ? .regular : .light))
                    .foregroundStyle(isActive ? Theme.accent : (hovered == module ? Theme.textPrimary : Theme.textTertiary))
                    .fixedSize()
                    .contentShape(Rectangle())
                    .onHover { inside in hovered = inside ? module : (hovered == module ? nil : hovered) }
                    .onTapGesture { appState.workspace = module }
                    .help(module.title)
            }
        }
    }

    /// On narrow windows: the main modules, with the rest in a menu.
    private var compactModules: some View {
        HStack(spacing: 10) {
            ForEach([Workspace.library, .develop], id: \.self) { module in
                Text(module.moduleName)
                    .font(.system(size: 13, weight: appState.workspace == module ? .regular : .light))
                    .foregroundStyle(appState.workspace == module ? Theme.accent : Theme.textTertiary)
                    .onTapGesture { appState.workspace = module }
            }
            Menu {
                ForEach(modules.filter { $0 != .library && $0 != .develop }) { module in
                    Button(module.title) { appState.workspace = module }
                }
            } label: {
                Text([Workspace.library, .develop].contains(appState.workspace) ? "More" : appState.workspace.moduleName)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func iconButton(_ systemImage: String, isOn: Bool, help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(isOn ? Theme.accent : Theme.textTertiary)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A thin strip at the window edge that shows or hides a side panel.
struct PanelEdgeToggle: View {
    let edge: HorizontalEdge
    @Binding var isShown: Bool

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isShown.toggle() }
        } label: {
            Image(systemName: "triangle.fill")
                .font(.system(size: 6))
                // Points the way the panel will move.
                .rotationEffect(.degrees((edge == .leading) == isShown ? -90 : 90))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 12)
                .frame(maxHeight: .infinity)
                .background(Theme.chrome)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isShown ? "Hide panel" : "Show panel")
    }
}

/// Bottom status line: the most recent notice and the photograph count.
struct StatusBar: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        HStack(spacing: 10) {
            if let notice = library.notice {
                Text(notice).lineLimit(1)
                Button {
                    library.notice = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("\(library.photos.count) of \(library.totalCount) photographs")
        }
        .font(.system(size: 10))
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 14)
        .frame(height: 20)
        .background(Theme.chrome)
    }
}
