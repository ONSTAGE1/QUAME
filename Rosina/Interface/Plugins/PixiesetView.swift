import SwiftUI
import RosinaPlugins

/// Pixieset delivery: collections of finished photographs, with what still
/// needs delivering and a button that prepares the upload.
struct PixiesetView: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var plugins: PluginsViewModel
    @State private var selectedID: String?
    @State private var newName = ""

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            list
                .frame(width: 240)
            Rectangle().fill(Theme.divider).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let collection = plugins.collections.first(where: { $0.id == selectedID }) {
                        CollectionDetail(collection: collection)
                            .id(collection.id)
                    } else {
                        intro
                    }
                }
                .padding(28)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.background)
        .onAppear { if selectedID == nil { selectedID = plugins.collections.first?.id } }
    }

    private var list: some View {
        SidePanel {
            CollapsibleSection("Pixieset Collections", edge: .leading) {
                if plugins.collections.isEmpty {
                    Text("No collections yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                ForEach(plugins.collections) { collection in
                    let pending = plugins.status(of: collection, catalogue: library.catalogue).pending.count
                    HStack {
                        Text(collection.name).lineLimit(1)
                        Spacer()
                        if pending > 0 {
                            Text("\(pending)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                                .help("\(pending) to deliver")
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(selectedID == collection.id ? Theme.accent : Theme.textPrimary)
                    .padding(.horizontal, 6)
                    .frame(height: 22)
                    .background(Rectangle().fill(selectedID == collection.id ? Theme.selection : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { selectedID = collection.id }
                }
            }
        } footer: {
            HStack(spacing: 6) {
                TextField("New collection", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(RosinaButtonStyle())
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(10)
            .overlay(alignment: .top) { Rectangle().fill(Theme.divider).frame(height: 1) }
        }
    }

    private func add() {
        plugins.addCollection(name: newName)
        newName = ""
        selectedID = plugins.collections.last?.id
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Deliver to Pixieset")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            ForEach([
                "1. Add a collection for each client gallery, and paste its Pixieset address.",
                "2. In the Library, select finished photographs and add them to the collection.",
                "3. Press Deliver. Rosina exports the photographs that are new or edited since the last delivery into an upload folder, shows the folder, and opens the collection in Pixieset.",
                "4. Drag the photographs from the folder into Pixieset's uploader.",
            ], id: \.self) { line in
                Text(line)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Rosina does not sign in to Pixieset or upload for you: the last step is done in Pixieset itself.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


private struct CollectionDetail: View {
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var plugins: PluginsViewModel
    @State var collection: DeliveryCollection
    @State private var limitsLongEdge = false
    @State private var confirmingRemoval = false

    var body: some View {
        let status = plugins.status(of: collection, catalogue: library.catalogue)
        VStack(alignment: .leading, spacing: 20) {
            Text(collection.name)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.textPrimary)

            HStack(spacing: 24) {
                count("To deliver", status.new.count)
                count("Edited since delivery", status.modified.count)
                count("Delivered", status.delivered.count)
            }

            if let progress = plugins.progress {
                HStack(spacing: 10) {
                    ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                        .frame(width: 240)
                    Text("\(progress.title) — \(progress.completed) of \(progress.total)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                HStack(spacing: 10) {
                    Button("Deliver \(status.pending.count) Photograph\(status.pending.count == 1 ? "" : "s")") {
                        plugins.deliver(collection, library: library, engine: develop.engine)
                    }
                    .buttonStyle(RosinaButtonStyle(prominent: true))
                    .disabled(status.pending.isEmpty)
                    Button("Show in Library") {
                        let ids = status.new + status.modified + status.delivered
                        library.clearFilters()
                        library.selection = Set(ids)
                        library.focusedID = ids.first
                    }
                    .buttonStyle(RosinaButtonStyle())
                }
            }

            section("Photographs") {
                let selected = library.selectedPhotos.map(\.id)
                HStack(spacing: 10) {
                    Button("Add \(selected.count) Selected") {
                        plugins.add(selected, to: collection, catalogue: library.catalogue)
                    }
                    .disabled(selected.isEmpty)
                    Button("Remove \(selected.count) Selected") {
                        plugins.remove(selected, from: collection, catalogue: library.catalogue)
                    }
                    .disabled(selected.isEmpty)
                }
                .buttonStyle(RosinaButtonStyle())
                Text("Select photographs in the Library or filmstrip first. Removing only takes them out of this collection.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
            }

            section("Pixieset") {
                row("Collection address") {
                    TextField("https://…pixieset.com/…", text: $collection.url)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 360)
                }
                if !collection.url.isEmpty && !DeliveryCollection.isValidPixiesetURL(collection.url) {
                    Text("This isn't a Pixieset address (it must start with https:// and be on pixieset.com). It won't be opened.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.warning)
                }
                row("Set") {
                    TextField("Optional, e.g. Ceremony", text: $collection.setName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                }
            }

            section("Files") {
                row("Format") {
                    Text("JPEG, sRGB").foregroundStyle(Theme.textPrimary)
                }
                row("Quality") {
                    Slider(value: $collection.quality, in: 0.5...1).frame(width: 200)
                    Text("\(Int((collection.quality * 100).rounded()))").monospacedDigit()
                }
                row("Size") {
                    Toggle("Limit long edge to", isOn: Binding(
                        get: { collection.longEdge != nil },
                        set: { collection.longEdge = $0 ? (collection.longEdge ?? 3000) : nil }))
                        .toggleStyle(.checkbox)
                    TextField("", value: Binding(get: { collection.longEdge ?? 3000 },
                                                 set: { collection.longEdge = max($0, 200) }),
                              format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                        .disabled(collection.longEdge == nil)
                    Text("pixels").foregroundStyle(Theme.textSecondary)
                }
                row("Watermark") {
                    TextField("None", text: $collection.watermarkText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                }
            }

            Button("Remove Collection…") { confirmingRemoval = true }
                .buttonStyle(RosinaButtonStyle())
                .confirmationDialog("Remove “\(collection.name)”?", isPresented: $confirmingRemoval) {
                    Button("Remove Collection", role: .destructive) {
                        plugins.removeCollection(collection, catalogue: library.catalogue)
                    }
                } message: {
                    Text("Rosina forgets this collection. Your photographs, and files already exported or uploaded, are not touched.")
                }

            if let message = plugins.message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .font(.system(size: 12))
        .onChange(of: collection) { _, newValue in plugins.updateCollection(newValue) }
    }

    private func count(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.system(size: 24, weight: .light).monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            content()
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 130, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}
