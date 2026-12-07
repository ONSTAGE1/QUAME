import SwiftUI
import AppKit
import RosinaCatalogue
import RosinaCulling

/// The Assisted Culling workspace: categories and controls, the photographs
/// in the chosen category, and the reasoning behind the focused photograph's score.
struct CullingWorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var culling: CullingViewModel

    var body: some View {
        Group {
            if library.photos.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal")
                        .font(.system(size: 40, weight: .thin))
                        .foregroundStyle(Theme.accent.opacity(0.7))
                    Text("Import a session in the Library to start culling.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
            } else {
                HSplitView {
                    if appState.showLeftPanel {
                        CullingSidebar()
                            .frame(minWidth: 220, idealWidth: 250, maxWidth: 340)
                    }
                    centre
                        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                    if appState.showRightPanel {
                        CullingDetailPanel()
                            .frame(minWidth: 260, idealWidth: 300, maxWidth: 420)
                    }
                }
            }
        }
        .task(id: library.photos.map(\.id)) {
            culling.setScope(library.photos, catalogue: library.catalogue)
        }
    }

    private var centre: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("\(culling.visiblePhotos.count) photograph\(culling.visiblePhotos.count == 1 ? "" : "s")")
                    .foregroundStyle(Theme.textSecondary)
                if let note = culling.lastRecommendation {
                    Text(note).foregroundStyle(Theme.accent)
                }
                Spacer()
                if library.selection.count > 1 {
                    Text("\(library.selection.count) selected")
                        .foregroundStyle(Theme.textSecondary)
                    Button("Mark as Rosina Select") {
                        culling.setCategory(.select, for: Array(library.selection))
                    }
                    .controlSize(.small)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Theme.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 1) }
            Rectangle().fill(Theme.divider).frame(height: 1)

            if culling.visiblePhotos.isEmpty {
                Text(emptyMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 230), spacing: 10)], spacing: 10) {
                        ForEach(culling.visiblePhotos) { photo in
                            CullingCell(photo: photo)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(Theme.background)
    }

    private var emptyMessage: String {
        if culling.unanalysedCount > 0 && culling.progress == nil {
            return "Nothing here yet.\n\(culling.unanalysedCount) photographs have not been analysed — press Analyse."
        }
        return "No photographs in this category."
    }
}

private struct CullingCell: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var culling: CullingViewModel
    let photo: PhotoRecord

    var body: some View {
        let isSelected = library.selection.contains(photo.id)
        let isFocused = library.focusedID == photo.id
        let score = culling.score(for: photo.id)
        VStack(spacing: 5) {
            ThumbnailImage(photo: photo, store: library.thumbnails)
                .frame(height: 130)
                .frame(maxWidth: .infinity)
            HStack(spacing: 6) {
                if let score {
                    Text("\(Int(score.total.rounded()))")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Theme.buttonFill))
                }
                if let group = culling.result.group(of: photo.id) {
                    Text(group.best == photo.id ? "Best of \(group.members.count)" : "\(group.isBurst ? "Burst" : "Similar") · \(group.members.count)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(group.best == photo.id ? Theme.accent : Theme.textTertiary)
                }
                Spacer(minLength: 2)
                if culling.isOverridden(photo.id) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.accent)
                        .help("You set this category")
                }
                if let flags = score?.flags, !flags.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.warning)
                        .help(flags.map(\.displayName).joined(separator: ", "))
                }
            }
            Text(photo.fileName)
                .font(.system(size: 10))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Theme.panelRaised : Theme.cell.opacity(0.55)))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isFocused ? Theme.accent : (isSelected ? Theme.accent.opacity(0.45) : Color.clear),
                              lineWidth: isFocused ? 2 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            let modifiers = NSEvent.modifierFlags
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                library.select(photo)
                appState.workspace = .library
                library.openLoupe()
            } else {
                library.select(photo, toggling: modifiers.contains(.command), extendingRange: modifiers.contains(.shift))
            }
        }
        .contextMenu {
            ForEach(CullCategory.allCases, id: \.self) { category in
                Button("Move to \(category.displayName)") { culling.setCategory(category, for: targetIDs) }
            }
            Divider()
            Button("Use Rosina's Recommendation") { culling.setCategory(nil, for: targetIDs) }
        }
    }

    private var targetIDs: [Int64] {
        library.selection.contains(photo.id) ? Array(library.selection) : [photo.id]
    }
}

/// Left panel: analysis, categories, weights and recommendations.
private struct CullingSidebar: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var culling: CullingViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                analysis
                categories
                weights
                recommendations
                Text("Analysis runs on this Mac. Rejecting a photograph only labels it; Rosina never deletes a file.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(12)
        }
        .background(Theme.panel)
    }

    private var analysis: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Analysis")
            if let progress = culling.progress {
                ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                    .tint(Theme.accent)
                HStack {
                    Text("Analysing \(progress.completed) of \(progress.total)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("Cancel") { culling.cancelAnalysis() }
                        .controlSize(.small)
                }
            } else {
                HStack {
                    Button(culling.unanalysedCount > 0 ? "Analyse \(culling.unanalysedCount) Photographs" : "All Analysed") {
                        culling.analyze(library.photos)
                    }
                    .controlSize(.small)
                    .disabled(culling.unanalysedCount == 0)
                    Spacer()
                    Button("Re-analyse") { culling.analyze(library.photos, force: true) }
                        .controlSize(.small)
                        .help("Analyse every photograph in the current view again")
                }
                if !culling.failedIDs.isEmpty {
                    Text("\(culling.failedIDs.count) could not be read (file missing or unsupported).")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.warning)
                }
            }
        }
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionHeading(title: "Categories")
                .padding(.bottom, 4)
            ForEach(CullCategory.allCases, id: \.self) { category in
                categoryRow(category.displayName, count: culling.count(category), filter: .category(category))
            }
            categoryRow("Not Analysed", count: culling.unanalysedCount, filter: .unanalysed)
            categoryRow("All Photographs", count: library.photos.count, filter: .all)
        }
    }

    private func categoryRow(_ title: String, count: Int, filter: CullingViewModel.Filter) -> some View {
        let isSelected = culling.filter == filter
        return Button {
            culling.filter = filter
        } label: {
            HStack {
                Text(title)
                Spacer()
                Text("\(count)").foregroundStyle(Theme.textTertiary)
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

    private var weights: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeading(title: "What Matters Most")
            weightSlider("Sharpness", \.sharpness)
            weightSlider("Expression", \.expression)
            weightSlider("Composition", \.composition)
            weightSlider("Exposure", \.exposure)
            Button("Reset Weights") { culling.weights = CullingWeights() }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(Theme.accent)
        }
    }

    private func weightSlider(_ title: String, _ keyPath: WritableKeyPath<CullingWeights, Double>) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((culling.weights[keyPath: keyPath] * 100).rounded()))")
                    .monospacedDigit()
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.textSecondary)
            Slider(value: Binding(get: { culling.weights[keyPath: keyPath] },
                                  set: { culling.weights[keyPath: keyPath] = $0 }), in: 0...1)
                .controlSize(.mini)
                .tint(Theme.accent)
        }
    }

    private var recommendations: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Select Automatically")
            HStack(spacing: 6) {
                ForEach([30, 50, 100], id: \.self) { count in
                    Button("Best \(count)") { choose(culling.recommendBest(count)) }
                }
            }
            .controlSize(.small)
            HStack(spacing: 6) {
                Button("Score \(Int(culling.scoreThreshold)) and Above") { choose(culling.recommendAboveThreshold()) }
                    .controlSize(.small)
                Stepper("", value: $culling.scoreThreshold, in: 0...100, step: 5)
                    .labelsHidden()
                    .controlSize(.small)
            }
            Button("Best of Every Burst") { choose(culling.recommendBestOfBursts()) }
                .controlSize(.small)
            Text("These select photographs; nothing changes until you act on the selection.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private func choose(_ ids: [Int64]) {
        culling.filter = .all
        library.selection = Set(ids)
        library.focusedID = ids.first
    }
}

/// Right panel: why the focused photograph scored as it did, and the decision controls.
private struct CullingDetailPanel: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var culling: CullingViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let photo = library.focusedPhoto {
                    detail(photo)
                } else {
                    Text("Select a photograph to see its analysis.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.panel)
    }

    @ViewBuilder
    private func detail(_ photo: PhotoRecord) -> some View {
        ThumbnailImage(photo: photo, store: library.thumbnails)
            .frame(maxWidth: .infinity)
            .frame(height: 190)
        Text(photo.fileName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.textPrimary)

        if let score = culling.score(for: photo.id) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(Int(score.total.rounded()))")
                    .font(.system(size: 34, weight: .light).monospacedDigit())
                    .foregroundStyle(Theme.accent)
                Text("quality score")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            VStack(spacing: 7) {
                bar("Sharpness", score.sharpness)
                bar("Exposure", score.exposure)
                bar("Composition", score.composition)
                if let expression = score.expression { bar("Expression", expression) }
            }
            ForEach(score.flags, id: \.self) { flag in
                Label(flag.displayName, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
            }
            if let analysis = culling.analysis(for: photo.id) {
                Text(analysis.faces.isEmpty ? "No faces found"
                     : "\(analysis.faces.count) face\(analysis.faces.count == 1 ? "" : "s") found")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
        } else {
            Text(culling.failedIDs.contains(photo.id) ? "This photograph could not be analysed." : "Not analysed yet.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
        }

        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Decision")
            if let recommended = culling.recommendedCategory(for: photo.id) {
                Text("Rosina recommends: \(recommended.displayName)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            let current = culling.category(for: photo.id)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(CullCategory.allCases, id: \.self) { category in
                    Button {
                        culling.setCategory(category, for: decisionIDs(photo))
                    } label: {
                        Text(category.displayName)
                            .font(.system(size: 11, weight: current == category ? .semibold : .regular))
                            .foregroundStyle(current == category ? Theme.accent : Theme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 5)
                                .fill(current == category ? Theme.cellFocused : Theme.panelRaised))
                    }
                    .buttonStyle(.plain)
                }
            }
            if culling.isOverridden(photo.id) {
                Button("Use Rosina's Recommendation") { culling.setCategory(nil, for: decisionIDs(photo)) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.accent)
            }
            Text("P select · X reject · U use recommendation")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
        }

        if let group = culling.result.group(of: photo.id) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading(title: group.isBurst ? "Burst · \(group.members.count) Frames" : "Similar · \(group.members.count) Frames")
                ForEach(group.members, id: \.self) { id in
                    if let member = library.photos.first(where: { $0.id == id }) {
                        Button {
                            library.select(member)
                        } label: {
                            HStack(spacing: 8) {
                                ThumbnailImage(photo: member, store: library.thumbnails)
                                    .frame(width: 66, height: 46)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(member.fileName)
                                        .font(.system(size: 10))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(id == group.best ? "Best · \(Int((culling.score(for: id)?.total ?? 0).rounded()))"
                                         : "\(Int((culling.score(for: id)?.total ?? 0).rounded()))")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(id == group.best ? Theme.accent : Theme.textSecondary)
                                }
                                Spacer()
                            }
                            .foregroundStyle(Theme.textPrimary)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 5)
                                .fill(id == photo.id ? Theme.selection : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func decisionIDs(_ photo: PhotoRecord) -> [Int64] {
        library.selection.contains(photo.id) ? Array(library.selection) : [photo.id]
    }

    private func bar(_ title: String, _ value: Double) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 82, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panelRaised)
                    Capsule().fill(Theme.accent.opacity(0.85))
                        .frame(width: max(geometry.size.width * min(max(value, 0), 1), 2))
                }
            }
            .frame(height: 6)
            Text("\(Int((value * 100).rounded()))")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 26, alignment: .trailing)
        }
    }
}
