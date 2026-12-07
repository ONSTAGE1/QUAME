import SwiftUI
import RosinaExport

/// The Export workspace: settings, presets and batch export of the selection.
struct ExportWorkspaceView: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var export: ExportViewModel
    @State private var newPresetName = ""
    @State private var limitsLongEdge = false

    @EnvironmentObject private var plugins: PluginsViewModel
    @State private var destinationKind = 0

    var body: some View {
        VStack(spacing: 0) {
            if plugins.isEnabled("pixieset") {
                HStack {
                    Picker("", selection: $destinationKind) {
                        Text("Export to Folder").tag(0)
                        Text("Deliver to Pixieset").tag(1)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 320)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background(Theme.panel)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 1) }
            }
            if destinationKind == 1 && plugins.isEnabled("pixieset") {
                PixiesetView()
            } else {
                folderExport
            }
        }
        .background(Theme.background)
    }

    private var folderExport: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                presets
                fileSettings
                sizing
                naming
                watermark
                destination
                action
            }
            .padding(32)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .onAppear { limitsLongEdge = export.settings.longEdge != nil }
    }

    private var selectionCount: Int { library.selectedPhotos.count }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(selectionCount == 0 ? "No photographs selected"
                 : "\(selectionCount) photograph\(selectionCount == 1 ? "" : "s") selected")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            Text("Exports are new files with your edits applied. Originals are never overwritten; if a file name is already taken, a number is added.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var presets: some View {
        section("Presets") {
            HStack(spacing: 8) {
                Menu("Apply Preset") {
                    ForEach(export.presets) { preset in
                        Button(preset.name) {
                            export.apply(preset)
                            limitsLongEdge = export.settings.longEdge != nil
                        }
                    }
                }
                .fixedSize()
                if !export.customPresets.isEmpty {
                    Menu("Delete Preset") {
                        ForEach(export.customPresets) { preset in
                            Button(preset.name) { export.deletePreset(preset) }
                        }
                    }
                    .fixedSize()
                }
                Spacer()
                TextField("New preset name", text: $newPresetName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                Button("Save Current") {
                    export.savePreset(named: newPresetName)
                    newPresetName = ""
                }
                .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var fileSettings: some View {
        section("File") {
            row("Format") {
                Picker("", selection: $export.settings.format) {
                    ForEach(ExportFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
            if export.settings.format == .jpeg {
                row("Quality") {
                    Slider(value: $export.settings.quality, in: 0.3...1)
                        .tint(Theme.accent)
                        .frame(width: 220)
                    Text("\(Int((export.settings.quality * 100).rounded()))")
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                row("Bit Depth") {
                    Picker("", selection: $export.settings.sixteenBit) {
                        Text("8-bit").tag(false)
                        Text("16-bit").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
            }
            row("Colour Space") {
                Picker("", selection: $export.settings.colorSpace) {
                    ForEach(ExportColorSpace.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
        }
    }

    private var sizing: some View {
        section("Size") {
            row("Resolution") {
                Toggle("Limit long edge to", isOn: Binding(
                    get: { limitsLongEdge },
                    set: { enabled in
                        limitsLongEdge = enabled
                        export.settings.longEdge = enabled ? (export.settings.longEdge ?? 2048) : nil
                    }))
                    .toggleStyle(.checkbox)
                TextField("", value: Binding(
                    get: { export.settings.longEdge ?? 2048 },
                    set: { export.settings.longEdge = max($0, 16) }), format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                    .disabled(!limitsLongEdge)
                Text("pixels").foregroundStyle(Theme.textSecondary)
            }
            row("Enlarge") {
                Picker("", selection: $export.settings.upscaleFactor) {
                    Text("Off").tag(1)
                    Text("2×").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 120)
                .disabled(limitsLongEdge)
                Text("Lanczos resampling with light sharpening").foregroundStyle(Theme.textTertiary)
            }
            row("DPI") {
                TextField("", value: Binding(
                    get: { export.settings.dpi },
                    set: { export.settings.dpi = min(max($0, 1), 2400) }), format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
            }
        }
    }

    private var naming: some View {
        section("File Naming") {
            row("Template") {
                TextField("{name}", text: $export.settings.namingTemplate)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 300)
            }
            row("Tokens") {
                Text(NamingTemplate.tokens.joined(separator: "  "))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
            }
            if let photo = library.selectedPhotos.first {
                row("Example") {
                    let context = NamingContext(
                        originalName: photo.originalURL.deletingPathExtension().lastPathComponent,
                        sequence: 1, captureDate: photo.captureDate, rating: photo.rating, camera: photo.cameraModel)
                    Text(NamingTemplate.render(export.settings.namingTemplate, context: context)
                         + "." + export.settings.format.fileExtension)
                        .foregroundStyle(Theme.textPrimary)
                }
            }
        }
    }

    private var watermark: some View {
        section("Watermark") {
            row("Text") {
                TextField("Leave empty for no watermark", text: $export.settings.watermarkText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 300)
            }
            row("Opacity") {
                Slider(value: $export.settings.watermarkOpacity, in: 0.1...1)
                    .tint(Theme.accent)
                    .frame(width: 220)
                    .disabled(export.settings.watermarkText.isEmpty)
            }
        }
    }

    private var destination: some View {
        section("Output Folder") {
            HStack(spacing: 10) {
                Text(export.settings.outputFolder.isEmpty ? "No folder chosen" : export.settings.outputFolder)
                    .foregroundStyle(export.settings.outputFolder.isEmpty ? Theme.warning : Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Button("Choose…") { export.chooseFolder() }
                Button("Open") { export.revealOutputFolder() }
                    .disabled(export.settings.outputFolder.isEmpty)
            }
        }
    }

    private var action: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let status = export.status {
                HStack(spacing: 12) {
                    ProgressView(value: Double(status.completed), total: Double(max(status.total, 1)))
                        .tint(Theme.accent)
                        .frame(width: 260)
                    Text("\(status.completed) of \(status.total) · \(status.fileName)")
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Button("Cancel") { export.cancel() }
                }
            } else {
                Button("Export \(selectionCount) Photograph\(selectionCount == 1 ? "" : "s")") {
                    export.export(library.selectedPhotos, catalogue: library.catalogue, engine: develop.engine)
                }
                .buttonStyle(RosinaButtonStyle(prominent: true))
                .disabled(selectionCount == 0 || export.settings.outputFolder.isEmpty)
                .opacity(selectionCount == 0 || export.settings.outputFolder.isEmpty ? 0.5 : 1)
            }

            if let summary = export.lastSummary {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Exported \(summary.exportedPaths.count) file\(summary.exportedPaths.count == 1 ? "" : "s")"
                         + (summary.wasCancelled ? " · cancelled" : ""))
                        .foregroundStyle(Theme.accent)
                    ForEach(Array(summary.failures.enumerated()), id: \.offset) { _, failure in
                        Text("Failed: \(failure.fileName) — \(failure.reason)")
                            .foregroundStyle(Theme.warning)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .font(.system(size: 12))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 16, weight: .light))
                .foregroundStyle(Theme.accent)
            content()
        }
        .font(.system(size: 12))
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 110, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}
