import SwiftUI
import RosinaAssistant
import RosinaCatalogue
import RosinaClaude
import RosinaCulling
import RosinaExport
import RosinaPresets

/// The optional Claude assistant. Rosina works fully without it.
///
/// What leaves the Mac: the conversation text, photograph metadata, Rosina's
/// analysis numbers and tone/colour statistics. Photographs themselves are
/// never sent; this version has no code path that uploads an image.
@MainActor
final class ClaudeViewModel: ObservableObject {
    struct Entry: Identifiable {
        enum Kind { case user, assistant, tool, notice }
        let id = UUID()
        var kind: Kind
        var text: String
    }

    struct Confirmation: Identifiable {
        let id = UUID()
        var description: String
    }

    @Published private(set) var hasKey = KeychainStore.apiKey() != nil
    @Published private(set) var transcript: [Entry] = []
    @Published private(set) var isBusy = false
    @Published private(set) var confirmation: Confirmation?
    @Published private(set) var queuedRequests: [Catalogue.AssistantRequest] = []

    private var host: AssistantHost?
    private var conversation: ClaudeConversation?
    private var catalogue: Catalogue?
    private var confirmationContinuation: CheckedContinuation<Bool, Never>?
    private var task: Task<Void, Never>?
    private weak var library: LibraryViewModel?
    private weak var develop: DevelopViewModel?
    private weak var culling: CullingViewModel?

    // MARK: Setup

    func attach(library: LibraryViewModel, develop: DevelopViewModel, culling: CullingViewModel,
                export: ExportViewModel, appState: AppState) {
        guard host == nil, let catalogue = library.catalogue else { return }
        self.catalogue = catalogue
        self.library = library
        self.develop = develop
        self.culling = culling

        let host = AssistantHost(catalogue: catalogue, presetsURL: AppPaths.presetsURL)
        host.statistics = { ImageStatistics.measure(url: $0) }
        host.onSelectPhotos = { [weak library] ids in
            Task { @MainActor in
                library?.clearFilters()
                library?.selection = Set(ids)
                library?.focusedID = ids.first
            }
        }
        host.onPrepareExport = { [weak export, weak appState] input in
            Task { @MainActor in
                guard let export else { return }
                var settings = export.settings
                if let format = input["format"]?.stringValue.flatMap(ExportFormat.init(rawValue:)) { settings.format = format }
                if let quality = input["quality"]?.doubleValue { settings.quality = min(max(quality, 0.3), 1) }
                if let edge = input["long_edge"]?.intValue { settings.longEdge = edge > 0 ? edge : nil }
                if let space = input["color_space"]?.stringValue.flatMap(ExportColorSpace.init(rawValue:)) { settings.colorSpace = space }
                if let template = input["naming_template"]?.stringValue { settings.namingTemplate = template }
                if let watermark = input["watermark_text"]?.stringValue { settings.watermarkText = watermark }
                export.settings = settings
                appState?.workspace = .export
            }
        }
        self.host = host

        let dispatcher = ToolDispatcher(host: host) { [weak self] _, description, _ in
            await self?.requestConfirmation(description) ?? false
        }
        conversation = ClaudeConversation(dispatcher: dispatcher) { body in
            guard let key = KeychainStore.apiKey() else { throw ClaudeError.missingKey }
            return try await ClaudeAPI.send(body: body, apiKey: key)
        }
        refreshQueue()
    }

    // MARK: API key

    func saveKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if KeychainStore.saveAPIKey(trimmed) {
            hasKey = true
            transcript.append(Entry(kind: .notice, text: "API key saved in your Mac's Keychain."))
        } else {
            transcript.append(Entry(kind: .notice, text: "The key could not be saved to the Keychain."))
        }
    }

    func removeKey() {
        KeychainStore.deleteAPIKey()
        hasKey = false
        newConversation()
    }

    // MARK: Conversation

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isBusy, let conversation else { return }
        // Scores depend on the user's current weights.
        if let weights = culling?.weights { host?.weights = { weights } }
        transcript.append(Entry(kind: .user, text: trimmed))
        isBusy = true
        task = Task { [weak self] in
            do {
                try await conversation.send(trimmed) { event in
                    await self?.handle(event)
                }
            } catch is CancellationError {
                self?.transcript.append(Entry(kind: .notice, text: "Stopped."))
            } catch {
                self?.transcript.append(Entry(kind: .notice, text: "\(error)"))
            }
            self?.isBusy = false
            self?.task = nil
        }
    }

    func stop() {
        task?.cancel()
        resolveConfirmation(false)
    }

    func newConversation() {
        stop()
        conversation?.reset()
        transcript = []
    }

    private func handle(_ event: ConversationEvent) {
        switch event {
        case .assistantText(let text):
            transcript.append(Entry(kind: .assistant, text: text))
        case .toolStarted(let name):
            transcript.append(Entry(kind: .tool, text: Self.toolLabel(name)))
        case .toolFinished(let name, let isError):
            if isError {
                transcript.append(Entry(kind: .tool, text: "\(Self.toolLabel(name)) — could not be completed"))
            }
            if RosinaTools.definition(name)?.access == .modifies { refreshAfterChange() }
        case .refused:
            transcript.append(Entry(kind: .notice, text: "Claude declined to respond to that request."))
        case .truncated:
            transcript.append(Entry(kind: .notice, text: "The reply was cut off at the length limit."))
        }
    }

    private static func toolLabel(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Brings the interface up to date after the catalogue changed.
    private func refreshAfterChange() {
        library?.reload()
        develop?.reloadFromCatalogue()
        if let library { culling?.reloadDecisions(scope: library.photos) }
    }

    // MARK: Confirmation

    private func requestConfirmation(_ description: String) async -> Bool {
        resolveConfirmation(false)
        confirmation = Confirmation(description: description)
        return await withCheckedContinuation { continuation in
            confirmationContinuation = continuation
        }
    }

    func resolveConfirmation(_ approved: Bool) {
        guard let continuation = confirmationContinuation else { return }
        confirmationContinuation = nil
        if let confirmation {
            transcript.append(Entry(kind: .notice, text: (approved ? "Approved: " : "Declined: ") + confirmation.description))
        }
        confirmation = nil
        continuation.resume(returning: approved)
    }

    // MARK: Requests from external Claude clients (MCP)

    func refreshQueue() {
        guard let catalogue else { return }
        let pending = (try? catalogue.assistantRequests()) ?? []
        if pending != queuedRequests { queuedRequests = pending }
    }

    func resolve(_ request: Catalogue.AssistantRequest, approve: Bool) {
        guard let catalogue, let host else { return }
        if approve, let input = JSONValue.parse(Data(request.input.utf8)) {
            do {
                let result = try host.perform(tool: request.tool, input: input)
                _ = try? catalogue.resolveAssistantRequest(id: request.id, status: "approved", result: result.text)
                refreshAfterChange()
            } catch {
                _ = try? catalogue.resolveAssistantRequest(id: request.id, status: "failed", result: "\(error)")
                transcript.append(Entry(kind: .notice, text: "Request failed: \(error)"))
            }
        } else {
            _ = try? catalogue.resolveAssistantRequest(id: request.id, status: "denied", result: nil)
        }
        refreshQueue()
    }
}
