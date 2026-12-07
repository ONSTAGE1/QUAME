import SwiftUI
import AppKit
import RosinaCatalogue
import RosinaLibrary

/// Pick / reject flag buttons.
struct FlagControl: View {
    let flag: PhotoFlag
    let onChange: (PhotoFlag) -> Void

    var body: some View {
        HStack(spacing: 6) {
            button(.picked, systemImage: "flag.fill", help: "Pick (P)")
            button(.rejected, systemImage: "xmark.square.fill", help: "Reject (X)")
        }
    }

    private func button(_ value: PhotoFlag, systemImage: String, help: String) -> some View {
        Button {
            onChange(flag == value ? .none : value)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 11))
                .foregroundStyle(flag == value ? Theme.accent : Theme.textTertiary.opacity(0.7))
        }
        .buttonStyle(.plain)
        .help(help + " — click again to unflag (U)")
    }
}

// MARK: - Import

/// Import options: add photographs where they are, or copy them (from a
/// memory card) into a folder first, organised by date and optionally renamed.
struct ImportSheet: View {
    @EnvironmentObject private var library: LibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("rosina.import.copy") private var copyFiles = false
    @AppStorage("rosina.import.destination") private var destination = ""
    @AppStorage("rosina.import.byDate") private var byDate = true
    @AppStorage("rosina.import.rename") private var rename = ""
    @AppStorage("rosina.import.skipDuplicates") private var skipDuplicates = true
    @State private var keywords = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(Theme.textPrimary)

            VStack(alignment: .leading, spacing: 4) {
                Text("From").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                ForEach(library.pendingImportSources.prefix(5), id: \.self) { url in
                    Text(url.path).lineLimit(1).truncationMode(.middle)
                }
                if library.pendingImportSources.count > 5 {
                    Text("and \(library.pendingImportSources.count - 5) more")
                        .foregroundStyle(Theme.textTertiary)
                }
            }

            Picker("", selection: $copyFiles) {
                Text("Add (leave files where they are)").tag(false)
                Text("Copy (e.g. from a memory card)").tag(true)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            if copyFiles {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("To").frame(width: 110, alignment: .leading)
                        Text(destination.isEmpty ? "Choose a folder" : destination)
                            .foregroundStyle(destination.isEmpty ? Theme.warning : Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose…", action: chooseDestination)
                            .buttonStyle(RosinaButtonStyle())
                    }
                    HStack {
                        Text("Organise").frame(width: 110, alignment: .leading)
                        Picker("", selection: $byDate) {
                            Text(ImportOrganisation.byDate.displayName).tag(true)
                            Text(ImportOrganisation.intoOneFolder.displayName).tag(false)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    HStack {
                        Text("Rename to").frame(width: 110, alignment: .leading)
                        TextField("Keep original names, or e.g. Smith-{date}-{seq}", text: $rename)
                            .textFieldStyle(.roundedBorder)
                    }
                    Text("The card is only read. Copies never replace existing files.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
            }

            HStack {
                Text("Keywords").frame(width: 110, alignment: .leading)
                TextField("Optional, comma-separated", text: $keywords)
                    .textFieldStyle(.roundedBorder)
            }
            Toggle("Don't import suspected duplicates (same name and size)", isOn: $skipDuplicates)
                .toggleStyle(.checkbox)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Import") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(library.pendingImportSources.isEmpty || (copyFiles && destination.isEmpty))
            }
        }
        .font(.system(size: 12))
        .padding(24)
        .frame(width: 560)
        .background(Theme.panel)
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { destination = url.path }
    }

    private func start() {
        var options = ImportOptions()
        if copyFiles, !destination.isEmpty {
            options.copyDestination = URL(fileURLWithPath: destination, isDirectory: true)
            options.organisation = byDate ? .byDate : .intoOneFolder
            options.renameTemplate = rename.trimmingCharacters(in: .whitespaces).isEmpty ? nil : rename
        }
        options.skipSuspectedDuplicates = skipDuplicates
        options.keywords = [keywords]
        let sources = library.pendingImportSources
        dismiss()
        library.importItems(sources, options: options)
    }
}

// MARK: - Smart collections

/// A smart collection being created or edited.
struct SmartCollectionDraft: Identifiable {
    let id = UUID()
    var collectionID: Int64?
    var name = "Smart Collection"
    var rules = SmartCollection(rules: [SmartRule(field: .rating, value: "4")])

    init() {}

    init(_ record: Catalogue.CollectionRecord) {
        collectionID = record.id
        name = record.name
        if let data = record.smartRules, let decoded = SmartCollection.decode(data) { rules = decoded }
    }
}

struct SmartCollectionEditor: View {
    @EnvironmentObject private var library: LibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: SmartCollectionDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.collectionID == nil ? "New Smart Collection" : "Edit Smart Collection")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            HStack {
                Text("Name").frame(width: 60, alignment: .leading)
                TextField("Name", text: $draft.name).textFieldStyle(.roundedBorder)
            }
            HStack {
                Text("Match")
                Picker("", selection: $draft.rules.matchAll) {
                    Text("all").tag(true)
                    Text("any").tag(false)
                }
                .labelsHidden()
                .fixedSize()
                Text("of these rules:")
            }
            ForEach($draft.rules.rules) { $rule in
                HStack(spacing: 8) {
                    Picker("", selection: Binding(get: { rule.field }, set: { field in
                        rule.field = field
                        if !field.operators.contains(rule.op) { rule.op = field.operators[0] }
                    })) {
                        ForEach(SmartRule.Field.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    Picker("", selection: $rule.op) {
                        ForEach(rule.field.operators, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    if rule.op != .isTrue && rule.op != .isFalse {
                        TextField(placeholder(rule.field), text: $rule.value)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        Spacer()
                    }
                    Button {
                        draft.rules.rules.removeAll { $0.id == rule.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                }
            }
            Button("Add Rule") { draft.rules.rules.append(SmartRule(field: .keyword)) }
                .buttonStyle(RosinaButtonStyle())
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    library.saveSmartCollection(id: draft.collectionID, name: draft.name, rules: draft.rules)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 12))
        .padding(24)
        .frame(width: 600)
        .background(Theme.panel)
    }

    private func placeholder(_ field: SmartRule.Field) -> String {
        switch field {
        case .rating: return "0–5"
        case .flag: return "picked, rejected or unflagged"
        case .colorLabel: return "red, yellow, green, blue, purple"
        case .captureDate: return "days, or yyyy-mm-dd"
        default: return "text"
        }
    }
}

// MARK: - Compare and survey

/// Two selected photographs side by side: the focused one (the select) and the next selected one (the candidate).
struct CompareView: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        let chosen = library.selectedPhotos
        let select = library.focusedPhoto.flatMap { focused in chosen.contains(focused) ? focused : nil } ?? chosen.first
        let candidate = chosen.first { $0.id != select?.id }
        HStack(spacing: 2) {
            if let select { pane(select, label: "Select") }
            if let candidate { pane(candidate, label: "Candidate") }
        }
        .padding(8)
        .background(Theme.background)
    }

    private func pane(_ photo: PhotoRecord, label: String) -> some View {
        VStack(spacing: 6) {
            FullImage(photo: photo)
            HStack(spacing: 10) {
                Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                Text(photo.displayName).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                Spacer()
                FlagControl(flag: photo.flag) { library.setFlag($0, forPhotoIDs: [photo.id]) }
                RatingControl(rating: photo.rating, starSize: 11) { library.setRating($0, forPhotoIDs: [photo.id]) }
            }
            .padding(.horizontal, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Rectangle().strokeBorder(library.focusedID == photo.id ? Color.white.opacity(0.3) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { library.focusedID = photo.id }
    }
}

/// Every selected photograph, as large as fits. Click a photograph's × to drop it from the survey.
struct SurveyView: View {
    @EnvironmentObject private var library: LibraryViewModel

    var body: some View {
        let chosen = library.selectedPhotos
        GeometryReader { geometry in
            let count = max(chosen.count, 1)
            let columns = max(1, Int(ceil(sqrt(Double(count) * Double(geometry.size.width / max(geometry.size.height, 1))))))
            let rows = Int(ceil(Double(count) / Double(columns)))
            let cellHeight = max((geometry.size.height - CGFloat(rows + 1) * 6) / CGFloat(max(rows, 1)), 60)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                ForEach(chosen) { photo in
                    ZStack(alignment: .topTrailing) {
                        ThumbnailImage(photo: photo, store: library.thumbnails)
                            .frame(maxWidth: .infinity)
                            .frame(height: cellHeight)
                            .background(library.focusedID == photo.id ? Theme.cellFocused : Theme.cell)
                        Button {
                            library.selection.remove(photo.id)
                            if library.selection.count < 2 { library.viewMode = .loupe }
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .padding(5)
                        .help("Remove from survey")
                    }
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 6) {
                            FlagControl(flag: photo.flag) { library.setFlag($0, forPhotoIDs: [photo.id]) }
                            RatingBadge(rating: photo.rating)
                        }
                        .padding(5)
                    }
                    .onTapGesture { library.focusedID = photo.id }
                }
            }
            .padding(6)
        }
        .background(Theme.background)
    }
}

/// A photograph decoded at screen size, for compare view.
private struct FullImage: View {
    @EnvironmentObject private var library: LibraryViewModel
    let photo: PhotoRecord
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Theme.background
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                ThumbnailImage(photo: photo, store: library.thumbnails)
            }
        }
        .task(id: photo.id) {
            image = await library.thumbnails.fullResolutionImage(for: photo)
        }
    }
}
