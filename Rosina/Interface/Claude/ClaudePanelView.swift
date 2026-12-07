import SwiftUI

/// The Claude panel: an optional assistant that works through Rosina's
/// approved tools. Every change it proposes is shown for approval first.
struct ClaudePanelView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var develop: DevelopViewModel
    @EnvironmentObject private var culling: CullingViewModel
    @EnvironmentObject private var export: ExportViewModel
    @EnvironmentObject private var claude: ClaudeViewModel
    @State private var input = ""
    @State private var keyInput = ""

    private let suggestions = [
        "Find the best 30 portraits from this shoot.",
        "Find photographs with closed eyes.",
        "Explain why this photograph looks underexposed.",
        "Recommend a colour grade for the selected photograph.",
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.divider).frame(height: 1)
            if claude.hasKey {
                transcript
                if !claude.queuedRequests.isEmpty { queue }
                if let confirmation = claude.confirmation { confirmationCard(confirmation) }
                composer
            } else {
                setup
            }
        }
        .background(Theme.panel)
        .onAppear {
            claude.attach(library: library, develop: develop, culling: culling, export: export, appState: appState)
        }
        .task {
            // Requests from an external Claude client arrive through the catalogue.
            while !Task.isCancelled {
                claude.refreshQueue()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(Theme.accent)
            Text("Claude")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            if claude.hasKey {
                Menu {
                    Button("New Conversation") { claude.newConversation() }
                    Button("Remove API Key") { claude.removeKey() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            Button {
                appState.showClaude = false
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Claude is optional")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(Theme.textPrimary)
                Text("Rosina works fully without it and without an internet connection. To use the assistant, add an Anthropic API key. It is stored only in your Mac's Keychain.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                SecureField("Anthropic API key", text: $keyInput)
                    .textFieldStyle(.roundedBorder)
                Button("Save Key") {
                    claude.saveKey(keyInput)
                    keyInput = ""
                }
                .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                privacy
            }
            .padding(14)
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionHeading(title: "What Claude Receives")
            ForEach([
                "Your messages, photograph metadata (file names, camera, lens, exposure), ratings, edit settings, Rosina's analysis scores and tone/colour statistics.",
                "Never your photographs. This version cannot send an image.",
                "Claude cannot delete, move or overwrite a photograph. Every edit, rating or category change is shown to you for approval first, and every edit can be undone.",
            ], id: \.self) { line in
                Text("• \(line)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if claude.transcript.isEmpty {
                        Text("Ask about this session, or try:")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                claude.send(suggestion)
                            } label: {
                                Text(suggestion)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panelRaised))
                            }
                            .buttonStyle(.plain)
                        }
                        privacy.padding(.top, 8)
                    }
                    ForEach(claude.transcript) { entry in
                        entryView(entry).id(entry.id)
                    }
                    if claude.isBusy && claude.confirmation == nil {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Working…")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .id("busy")
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: claude.transcript.count) { _, _ in
                if let last = claude.transcript.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func entryView(_ entry: ClaudeViewModel.Entry) -> some View {
        switch entry.kind {
        case .user:
            Text(entry.text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.buttonFill))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .textSelection(.enabled)
        case .assistant:
            Text(entry.text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .tool:
            Label(entry.text, systemImage: "wrench.and.screwdriver")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
        case .notice:
            Text(entry.text)
                .font(.system(size: 11))
                .foregroundStyle(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func confirmationCard(_ confirmation: ClaudeViewModel.Confirmation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CLAUDE WANTS TO MAKE A CHANGE")
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.accent)
            Text(confirmation.description)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Approve") { claude.resolveConfirmation(true) }
                    .keyboardShortcut(.defaultAction)
                Button("Decline") { claude.resolveConfirmation(false) }
                Spacer()
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(Theme.panelRaised)
        .overlay(alignment: .top) { Rectangle().fill(Theme.warning).frame(height: 2) }
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("REQUESTS FROM AN EXTERNAL CLAUDE (MCP)")
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.accent)
            ForEach(claude.queuedRequests) { request in
                VStack(alignment: .leading, spacing: 6) {
                    Text(request.description)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Approve") { claude.resolve(request, approve: true) }
                        Button("Decline") { claude.resolve(request, approve: false) }
                        Spacer()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(Theme.panelRaised)
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Ask Claude…", text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panelRaised))
                .onSubmit(submit)
            if claude.isBusy {
                Button("Stop") { claude.stop() }
                    .controlSize(.small)
            } else {
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(input.trimmingCharacters(in: .whitespaces).isEmpty ? Theme.textTertiary : Theme.accent)
                }
                .buttonStyle(.plain)
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(10)
    }

    private func submit() {
        claude.send(input)
        input = ""
    }
}
