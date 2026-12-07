import SwiftUI
import RosinaDevelop

/// Chooses which parts of an edit to copy or synchronise.
struct SettingsGroupsSheet: View {
    enum Mode: Identifiable {
        case copy, sync
        var id: Self { self }
    }

    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    @State private var groups = SettingsGroup.defaultSelection

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode == .copy ? "Copy Settings" : "Synchronise Settings")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            Text(mode == .copy
                 ? "Choose what to copy from \(develop.photo?.displayName ?? "this photograph"). Paste with ⇧⌘V."
                 : "Apply the chosen parts of \(develop.photo?.displayName ?? "this photograph")'s edit to the other \(max(library.selection.count - 1, 0)) selected photographs.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                ForEach(SettingsGroup.allCases, id: \.self) { group in
                    Toggle(group.displayName, isOn: Binding(
                        get: { groups.contains(group) },
                        set: { if $0 { groups.insert(group) } else { groups.remove(group) } }))
                        .toggleStyle(.checkbox)
                }
            }
            HStack {
                Button("Check All") { groups = Set(SettingsGroup.allCases) }
                Button("Check None") { groups = [] }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .copy ? "Copy" : "Synchronise") {
                    if mode == .copy {
                        develop.copySettings(groups: groups)
                    } else {
                        let changed = develop.syncSettings(groups: groups, to: library.selectedPhotos)
                        library.notice = "Synchronised settings to \(changed) photograph\(changed == 1 ? "" : "s")."
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(groups.isEmpty || develop.photo == nil)
            }
        }
        .font(.system(size: 12))
        .padding(24)
        .frame(width: 520)
        .background(Theme.panel)
    }
}
