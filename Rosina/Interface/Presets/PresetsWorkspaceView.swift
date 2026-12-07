import SwiftUI
import RosinaCatalogue
import RosinaDevelop
import RosinaPresets

/// The Presets workspace: browse presets previewed on the current photograph,
/// apply them at any strength to one or many photographs, and manage them.
struct PresetsWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var presets: PresetsViewModel

    var body: some View {
        Group {
            if library.photos.isEmpty {
                Text("Import photographs in the Library to preview and apply presets.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
            } else {
                VStack(spacing: 0) {
                    HSplitView {
                        if appState.showLeftPanel {
                            categories
                                .frame(minWidth: 180, idealWidth: 210, maxWidth: 280)
                        }
                        centre
                            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                        if appState.showRightPanel {
                            PresetActionPanel()
                                .frame(minWidth: 280, idealWidth: 320, maxWidth: 440)
                        }
                    }
                    if appState.showFilmstrip {
                        FilmstripView()
                            .frame(height: FilmstripView.height)
                    }
                }
            }
        }
        .task(id: library.focusedID) {
            if library.focusedID == nil, let first = library.photos.first { library.select(first) }
            develop.load(library.focusedPhoto, catalogue: library.catalogue)
        }
        // Re-render previews when the photograph finishes loading, or the category or library changes.
        .task(id: PreviewKey(photo: develop.photo?.id, ready: develop.previewImage != nil,
                             category: presets.category, count: presets.library.userPresets.count)) {
            if develop.previewImage != nil { presets.refreshPreviews(develop: develop) }
        }
    }

    private struct PreviewKey: Equatable {
        var photo: Int64?
        var ready: Bool
        var category: PresetCategory
        var count: Int
    }

    private var categories: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                SectionHeading(title: "Categories")
                    .padding(.bottom, 6)
                ForEach(PresetCategory.allCases, id: \.self) { category in
                    let isSelected = presets.category == category
                    Button {
                        presets.category = category
                    } label: {
                        HStack {
                            Text(category.displayName)
                            Spacer()
                            Text("\(presets.library.presets(in: category).count)")
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(isSelected ? Theme.accent : Theme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(isSelected ? Theme.selection : Color.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
        .background(Theme.panel)
    }

    private var centre: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 12)], spacing: 12) {
                    ForEach(presets.presets) { preset in
                        let isSelected = presets.selectedID == preset.id
                        VStack(spacing: 6) {
                            ZStack {
                                Theme.cell.opacity(0.5)
                                if let image = presets.previews[preset.id] {
                                    Image(nsImage: image)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                            }
                            .frame(height: 140)
                            HStack(spacing: 5) {
                                Text(preset.name)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Theme.accent : Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                if let camera = preset.cameraModel {
                                    Image(systemName: "camera")
                                        .font(.system(size: 9))
                                        .foregroundStyle(Theme.accent)
                                        .help("Profile for \(camera)")
                                }
                                if !preset.isBuiltIn {
                                    Text("MINE")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(Theme.textTertiary)
                                }
                            }
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Theme.panelRaised : Theme.cell.opacity(0.4)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isSelected ? Theme.accent : Color.clear, lineWidth: 2))
                        .contentShape(Rectangle())
                        .onTapGesture { presets.selectedID = preset.id }
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.background)
    }
}

private struct PresetActionPanel: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var presets: PresetsViewModel
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let message = presets.message {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                apply
                manage
                reference
            }
            .padding(14)
        }
        .background(Theme.panel)
    }

    private var apply: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionHeading(title: "Apply")
            if let preset = presets.selected {
                Text(preset.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                AdjustmentSlider(title: "Strength", range: 0...150, defaultValue: 100, fractionDigits: 0,
                                 value: $presets.strength, onCommit: {})
                Button("Apply to This Photograph") {
                    let strength = presets.strength / 100
                    develop.update("Preset: \(preset.name)") { preset.apply(to: &$0, strength: strength) }
                }
                .controlSize(.small)
                let selection = library.selectedPhotos
                Button("Apply to \(selection.count) Selected Photographs") {
                    let strength = presets.strength / 100
                    let changed = develop.applyToPhotos(selection, label: "Preset: \(preset.name)") {
                        preset.apply(to: &$0, strength: strength)
                    }
                    presets.message = "Applied “\(preset.name)” to \(changed) photograph\(changed == 1 ? "" : "s")."
                }
                .controlSize(.small)
                .disabled(selection.count < 2)
                Text("A preset changes colour, tone and detail. Crop, masks and retouching are kept. Each application is one undoable step.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Choose a preset to apply it.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
            }

            let profiled = library.selectedPhotos.filter { presets.library.cameraProfile(for: $0.cameraModel) != nil }
            Button("Apply Camera Profiles to \(profiled.count) Selected") {
                var changed = 0
                for photo in profiled {
                    guard let profile = presets.library.cameraProfile(for: photo.cameraModel) else { continue }
                    changed += develop.applyToPhotos([photo], label: "Camera Profile: \(profile.name)") { profile.apply(to: &$0) }
                }
                presets.message = "Applied camera profiles to \(changed) photograph\(changed == 1 ? "" : "s")."
            }
            .controlSize(.small)
            .disabled(profiled.isEmpty)
        }
    }

    private var manage: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionHeading(title: "Manage")
            HStack {
                TextField("New preset name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                Button("Save Current Edit") {
                    presets.saveCurrent(develop.settings, name: newName)
                    newName = ""
                }
                .controlSize(.small)
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Saved in \(presets.category.displayName).")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
            HStack {
                Button("Import…") { presets.importFiles() }
                if let preset = presets.selected {
                    Button("Export…") { presets.export(preset) }
                    if !preset.isBuiltIn {
                        Button("Delete") { presets.delete(preset) }
                    }
                }
            }
            .controlSize(.small)

            if let preset = presets.selected, !preset.isBuiltIn {
                if let camera = preset.cameraModel {
                    Button("Stop Using as Profile for \(camera)") { presets.setCameraProfile(preset, cameraModel: nil) }
                        .controlSize(.small)
                } else if let camera = develop.photo?.cameraModel {
                    Button("Use as Profile for \(camera)") { presets.setCameraProfile(preset, cameraModel: camera) }
                        .controlSize(.small)
                }
            }
        }
    }

    private var reference: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionHeading(title: "Match a Reference")
            Button(presets.isMatching ? "Analysing…" : "Choose Reference Photograph…") {
                presets.matchReference(to: develop.photo)
            }
            .controlSize(.small)
            .disabled(presets.isMatching || develop.photo == nil)

            if let recipe = presets.recipe {
                if let name = presets.referenceName {
                    Text("Proposed recipe from \(name)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }
                if recipe.content.values.isEmpty {
                    Text("The two photographs already match closely; nothing to change.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(recipe.content.values.keys.sorted(), id: \.self) { key in
                        HStack {
                            Text(Adjustments.descriptor(AdjustmentID(key))?.name ?? key)
                            if key.hasPrefix("grading.") {
                                Text(key.split(separator: ".").dropFirst().first.map { "(\($0))" } ?? "")
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                            Text(String(format: "%+.2f", recipe.content.values[key] ?? 0))
                                .monospacedDigit()
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(recipe.explanation, id: \.self) { reason in
                        Text("• \(reason)")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    HStack {
                        Button("Apply Recipe") {
                            let preset = Preset(name: "Reference Match", category: presets.category, content: recipe.content)
                            develop.update("Reference Match") { preset.apply(to: &$0) }
                        }
                        Button("Discard") { presets.clearRecipe() }
                    }
                    .controlSize(.small)
                }
            }
            Text("Compares overall brightness, contrast, colour balance and tint. It cannot copy local edits or lighting.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
