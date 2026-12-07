import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ClaudeError: Error, CustomStringConvertible, Equatable {
    case missingKey
    case authentication
    case rateLimited(retryAfter: Double?)
    case overloaded
    case badRequest(String)
    case server(Int, String)
    case network(String)
    case malformedResponse

    public var description: String {
        switch self {
        case .missingKey: return "No Claude API key is saved. Add one in the Claude panel."
        case .authentication: return "The Claude API key was not accepted. Check the key in the Claude panel."
        case .rateLimited: return "Claude's rate limit was reached. Try again shortly."
        case .overloaded: return "Claude is temporarily overloaded. Try again shortly."
        case .badRequest(let message): return "Claude rejected the request: \(message)"
        case .server(let code, let message): return "Claude returned an error (\(code)): \(message)"
        case .network(let message): return "Could not reach Claude: \(message)"
        case .malformedResponse: return "Claude's response could not be read."
        }
    }

    var isRetryable: Bool {
        switch self {
        case .rateLimited, .overloaded, .network: return true
        case .server(let code, _): return code >= 500
        default: return false
        }
    }
}

/// Builds Messages API requests and reads responses. Raw HTTPS: there is no
/// official Anthropic SDK for Swift.
public enum ClaudeAPI {
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let apiVersion = "2026-10-21"
    public static let model = "claude-opus-5-5"
    /// Lets the API route a declined request to a fallback model in the same call.
    public static let fallbackBeta = "server-side-fallback-2026-07-01"

    public static let systemPrompt = """
    You are the assistant inside Rosina, a professional photo editing application for macOS. You help a photographer \
    cull, edit, retouch and export their photographs by using Rosina's tools.

    How to work:
    - Find out before you act. Use get_session_info, list_photos and get_photo_metadata to learn about the session, \
    and list_adjustments before proposing edits so every adjustment id and value is valid.
    - You cannot see photographs. You work from metadata, Rosina's on-device analysis (sharpness, faces, eyes, \
    exposure, culling scores) and the numeric tone and colour statistics from get_image_statistics. Say so plainly \
    when a question needs visual judgement you cannot make, and never describe how an image looks beyond what the \
    numbers support.
    - Tools that change edits, ratings, categories or presets ask the user to confirm. If the user declines, accept \
    it and do not retry. Edits are non-destructive and undoable; originals are never modified, and you have no \
    ability to delete photographs.
    - Prefer modest, natural adjustments. Explain briefly what you changed and why, in a photographer's terms.
    - When you select or recommend photographs, use select_photos so the user sees them in Rosina.
    """

    /// The JSON body of a Messages request.
    public static func requestBody(messages: [JSONValue], tools: [ToolDefinition] = RosinaTools.all,
                                   maxTokens: Int = 16000) -> JSONValue {
        .object([
            "model": .string(model),
            "max_tokens": .number(Double(maxTokens)),
            // Thinking is always on for this model; effort is the control.
            "output_config": .object(["effort": .string("medium")]),
            "fallbacks": .string("default"),
            // The system prompt and tool list never change, so they are cached.
            "system": .array([.object(["type": .string("text"), "text": .string(systemPrompt),
                                       "cache_control": .object(["type": .string("ephemeral")])])]),
            "tools": .array(tools.map { tool in
                .object(["name": .string(tool.name), "description": .string(tool.description),
                         "input_schema": tool.inputSchema])
            }),
            "messages": .array(messages),
        ])
    }

    public static func request(body: JSONValue, apiKey: String) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        request.httpBody = Data(body.text.utf8)
        return request
    }

    /// Turns an HTTP status and body into a typed error, or `nil` on success.
    public static func error(status: Int, body: Data, retryAfter: Double? = nil) -> ClaudeError? {
        guard status < 200 || status >= 300 else { return nil }
        let message = JSONValue.parse(body)?["error"]?["message"]?.stringValue ?? "HTTP \(status)"
        switch status {
        case 401, 403: return .authentication
        case 429: return .rateLimited(retryAfter: retryAfter)
        case 529: return .overloaded
        case 400, 404, 413, 422: return .badRequest(message)
        default: return .server(status, message)
        }
    }

    /// Sends a request with URLSession, retrying transient failures twice.
    public static func send(body: JSONValue, apiKey: String) async throws -> JSONValue {
        var lastError = ClaudeError.malformedResponse
        for attempt in 0..<3 {
            if attempt > 0 {
                var delay = Double(attempt) * 2
                if case .rateLimited(let retryAfter?) = lastError { delay = min(max(retryAfter, 1), 30) }
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            do {
                let (data, response) = try await URLSession.shared.data(for: request(body: body, apiKey: apiKey))
                guard let http = response as? HTTPURLResponse else { throw ClaudeError.malformedResponse }
                let retryAfter = http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init)
                if let failure = error(status: http.statusCode, body: data, retryAfter: retryAfter) { throw failure }
                guard let value = JSONValue.parse(data) else { throw ClaudeError.malformedResponse }
                return value
            } catch let failure as ClaudeError {
                lastError = failure
                if !failure.isRetryable { throw failure }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = .network(error.localizedDescription)
            }
        }
        throw lastError
    }
}

/// Something that happened during a turn, for the interface to show.
public enum ConversationEvent: Equatable, Sendable {
    case assistantText(String)
    case toolStarted(name: String)
    case toolFinished(name: String, isError: Bool)
    /// Claude or its safety systems declined to continue.
    case refused
    /// The reply was cut off by the output limit.
    case truncated
}

/// One conversation with Claude, including the tool-use loop.
///
/// The full history is kept and sent each turn. Assistant content is stored
/// exactly as received (thinking and fallback blocks included), as the API
/// requires.
public final class ClaudeConversation: @unchecked Sendable {
    public typealias Transport = @Sendable (_ body: JSONValue) async throws -> JSONValue

    public private(set) var messages: [JSONValue] = []
    private let transport: Transport
    private let dispatcher: ToolDispatcher
    /// Safety limit on tool rounds within one user turn.
    public var maximumToolRounds = 25

    public init(dispatcher: ToolDispatcher, transport: @escaping Transport) {
        self.dispatcher = dispatcher
        self.transport = transport
    }

    public func reset() { messages = [] }

    /// Sends a user message and runs until Claude finishes its turn.
    public func send(_ text: String, onEvent: @Sendable (ConversationEvent) async -> Void) async throws {
        messages.append(.object(["role": .string("user"), "content": .string(text)]))
        let checkpoint = messages.count - 1
        do {
            try await run(onEvent: onEvent)
        } catch {
            // Leave the history as it was before this turn so it stays valid.
            messages.removeSubrange(checkpoint...)
            throw error
        }
    }

    private func run(onEvent: @Sendable (ConversationEvent) async -> Void) async throws {
        var rounds = 0
        while true {
            try Task.checkCancellation()
            let response = try await transport(ClaudeAPI.requestBody(messages: messages))
            guard let content = response["content"]?.arrayValue else { throw ClaudeError.malformedResponse }
            let stopReason = response["stop_reason"]?.stringValue ?? ""

            // A refusal carries no usable content: report it and end the turn
            // without storing it in the history.
            if stopReason == "refusal" {
                await onEvent(.refused)
                messages.append(.object(["role": .string("assistant"), "content": .array([
                    .object(["type": .string("text"), "text": .string("(Claude declined to respond to this request.)")]),
                ])]))
                return
            }

            messages.append(.object(["role": .string("assistant"), "content": .array(content)]))
            for block in content where block["type"]?.stringValue == "text" {
                if let text = block["text"]?.stringValue, !text.isEmpty { await onEvent(.assistantText(text)) }
            }

            switch stopReason {
            case "tool_use":
                rounds += 1
                var results: [JSONValue] = []
                for block in content where block["type"]?.stringValue == "tool_use" {
                    guard let id = block["id"]?.stringValue, let name = block["name"]?.stringValue else { continue }
                    await onEvent(.toolStarted(name: name))
                    let outcome = rounds > maximumToolRounds
                        ? ToolOutcome(content: "Tool limit for this turn reached. Summarise what you have and stop.", isError: true)
                        : await dispatcher.execute(name: name, input: block["input"] ?? .object([:]))
                    await onEvent(.toolFinished(name: name, isError: outcome.isError))
                    var result: [String: JSONValue] = ["type": .string("tool_result"), "tool_use_id": .string(id),
                                                       "content": .string(outcome.content)]
                    if outcome.isError { result["is_error"] = .bool(true) }
                    results.append(.object(result))
                }
                guard !results.isEmpty else { return }
                // Every result for this turn goes back in one user message.
                messages.append(.object(["role": .string("user"), "content": .array(results)]))
            case "pause_turn":
                continue        // the server paused a long turn: ask it to carry on
            case "max_tokens":
                await onEvent(.truncated)
                return
            default:
                return
            }
        }
    }
}
