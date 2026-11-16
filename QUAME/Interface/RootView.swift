import SwiftUI

/// The main window: top bar, navigation sidebar and the active workspace.
struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var culling: CullingViewModel
    @State private var keyboard = KeyboardMonitor()

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            Rectangle().fill(Theme.divider).frame(height: 1)
            HStack(spacing: 0) {
                SidebarView()
                    .frame(width: 216)
                Rectangle().fill(Theme.divider).frame(width: 1)
                workspaceContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if appState.showClaude {
                    Rectangle().fill(Theme.divider).frame(width: 1)
                    ClaudePanelView()
                        .frame(width: 340)
                }
            }
            StatusBar()
        }
        .background(Theme.background)
        .onAppear {
            // A newly imported session is analysed automatically, on this Mac.
            library.onPhotosImported = { photos in
                culling.setScope(library.photos, catalogue: library.catalogue)
                culling.analyze(photos)
            }
            keyboard.start { event in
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

/// Top navigation bar: product mark, workspace title, search and import.
struct TopBar: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        HStack(spacing: 16) {
            Text("QUAME")
                .font(.system(size: 15, weight: .semibold))
                .tracking(5)
                .foregroundStyle(Theme.gold)
                .frame(width: 184, alignment: .leading)

            Text(appState.workspace.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            Spacer()

            Button {
                appState.showClaude.toggle()
            } label: {
                Label("Claude", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(appState.showClaude ? Theme.gold : Theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(appState.showClaude ? Theme.goldMuted : Color.clear))
            }
            .buttonStyle(.plain)
            .help("Show or hide the optional Claude assistant")

            if appState.workspace == .library {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.textTertiary)
                    TextField("Search name, folder, camera, lens", text: $library.filter.searchText)
                        .textFieldStyle(.plain)
                        .foregroundStyle(Theme.textPrimary)
                    if !library.filter.searchText.isEmpty {
                        Button {
                            library.filter.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(width: 300)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panelRaised))

                Button {
                    library.presentImportPanel()
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.gold))
                }
                .buttonStyle(.plain)
                .disabled(library.importStatus != nil)
                .help("Import photographs or folders (⇧⌘I)")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .background(Theme.panel)
    }
}

/// Left navigation panel listing the ten workspaces.
struct SidebarView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionHeading(title: "Workspaces")
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 6)
            ForEach(Workspace.allCases) { workspace in
                SidebarRow(workspace: workspace, isSelected: appState.workspace == workspace) {
                    appState.workspace = workspace
                }
            }
            Spacer()
            Text("Your Vision. Your Workflow. Your Edit.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
                .padding(14)
        }
        .frame(maxHeight: .infinity)
        .background(Theme.panel)
    }
}

private struct SidebarRow: View {
    let workspace: Workspace
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: workspace.systemImage)
                    .font(.system(size: 13))
                    .frame(width: 18)
                Text(workspace.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                Spacer()
                if !workspace.isAvailable, let module = workspace.module {
                    Text("P\(module.phase)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                        .help("Planned for Phase \(module.phase)")
                }
            }
            .foregroundStyle(isSelected ? Theme.gold : (workspace.isAvailable ? Theme.textPrimary : Theme.textSecondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Theme.goldMuted : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }
}

/// Bottom status line: import progress and the most recent notice.
struct StatusBar: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        HStack(spacing: 10) {
            if let status = library.importStatus {
                ProgressView(value: Double(status.completed), total: Double(max(status.total, 1)))
                    .progressViewStyle(.linear)
                    .tint(Theme.gold)
                    .frame(width: 180)
                Text(status.total > 0
                     ? "Importing \(status.completed) of \(status.total) · \(status.fileName)"
                     : status.fileName)
                    .lineLimit(1)
                Button("Cancel") { library.cancelImport() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.gold)
            } else if let notice = library.notice {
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
        .font(.system(size: 11))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(Theme.panel)
    }
}
