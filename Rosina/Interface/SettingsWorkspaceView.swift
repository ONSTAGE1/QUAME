import SwiftUI
import AppKit
import RosinaModules
import RosinaPlugins
import RosinaExport
import RosinaAIModels

/// Settings: catalogue location, thumbnail cache and module status.
struct SettingsWorkspaceView: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var plugins: PluginsViewModel
    @State private var cacheSize: Int64 = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                section("Plugins") {
                    ForEach(PluginRegistry.builtIn) { plugin in
                        HStack(alignment: .top, spacing: 12) {
                            Toggle("", isOn: Binding(get: { plugins.isEnabled(plugin.id) },
                                                     set: { plugins.setEnabled(plugin.id, $0) }))
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .controlSize(.small)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(plugin.name + (plugin.usesNetwork ? "  ·  uses the internet" : ""))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(plugin.summary)
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .font(.system(size: 12))
                    }
                    if plugins.isEnabled("edit-in") {
                        Text("Edit In apps")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .padding(.top, 6)
                        ForEach(plugins.editors) { editor in
                            EditorRow(editor: editor)
                        }
                        Button("Add App…") { plugins.addEditor() }
                            .buttonStyle(RosinaButtonStyle())
                        Text("Choose any Mac app, for example your retouching app. Rosina sends it a rendered copy with your edits, adds the copy to the catalogue, and picks up the app's changes when you come back to Rosina. Originals are never changed.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                section("Catalogue") {
                    row("Location", library.catalogueLocation.path)
                    row("Photographs", "\(library.totalCount)")
                    Text("The catalogue stores references to your photographs. Rosina never modifies, moves or deletes an original file.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Button("Show Catalogue in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([library.catalogueLocation])
                    }
                }

                section("Thumbnail Cache") {
                    row("Location", AppPaths.thumbnailDirectory.path)
                    row("Size", ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file))
                    Button("Clear Thumbnail Cache") {
                        library.thumbnails.clearAll()
                        refreshCacheSize()
                    }
                    Text("Thumbnails are rebuilt automatically from the originals when needed.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }

                section("Local AI") {
                    let system = SystemCapabilities.detect()
                    row("Graphics", system.gpuName ?? "Not available")
                    row("Memory", ByteCountFormatter.string(fromByteCount: Int64(system.physicalMemoryBytes), countStyle: .memory)
                        + (system.hasUnifiedMemory ? " unified" : ""))
                    row("Rosina Using", ByteCountFormatter.string(fromByteCount: Int64(ModelManager.memoryFootprint()), countStyle: .memory))
                    row("Processors", "\(system.processorCount)")
                    let models = ModelRecord.scan(AppPaths.modelsDirectory)
                    row("Custom Models", models.isEmpty ? "None installed"
                        : models.map { "\($0.name) \($0.version)" }.joined(separator: ", "))
                    Text("Rosina's AI features currently use Apple's built-in on-device models for faces, people and subjects, together with Rosina's own image processing. No custom-trained model ships yet. Core ML models placed in the Models folder are discovered here.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Button("Show Models Folder") {
                        try? FileManager.default.createDirectory(at: AppPaths.modelsDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(AppPaths.modelsDirectory)
                    }
                }

                section("Modules") {
                    ForEach(ModuleRegistry.all) { module in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(module.name)
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: 170, alignment: .leading)
                            Text(module.status == .available ? "Available" : "Planned · Phase \(module.phase)")
                                .foregroundStyle(module.status == .available ? Theme.accent : Theme.textTertiary)
                                .frame(width: 130, alignment: .leading)
                            Text(module.summary)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .font(.system(size: 12))
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .onAppear { refreshCacheSize() }
    }

    private func refreshCacheSize() {
        let generator = library.thumbnails.generator
        DispatchQueue.global(qos: .utility).async {
            let size = generator.cacheSize()
            Task { @MainActor in cacheSize = size }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(Theme.accent)
            content()
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
        }
        .font(.system(size: 12))
    }
}

/// One external editor: name, file format and removal.
private struct EditorRow: View {
    @EnvironmentObject private var plugins: PluginsViewModel
    @State var editor: ExternalEditor

    var body: some View {
        HStack(spacing: 10) {
            TextField("Name", text: $editor.name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 150)
            Picker("", selection: $editor.format) {
                Text("TIFF").tag(ExportFormat.tiff)
                Text("JPEG").tag(ExportFormat.jpeg)
                Text("PNG").tag(ExportFormat.png)
            }
            .labelsHidden()
            .frame(width: 80)
            Toggle("16-bit", isOn: $editor.sixteenBit)
                .toggleStyle(.checkbox)
                .disabled(editor.format == .jpeg)
            Picker("", selection: $editor.colorSpace) {
                ForEach(ExportColorSpace.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)
            Text(editor.appPath)
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Remove") { plugins.removeEditor(editor) }
                .buttonStyle(RosinaButtonStyle())
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .onChange(of: editor) { _, newValue in plugins.updateEditor(newValue) }
    }
}
