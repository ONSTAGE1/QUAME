import XCTest
@testable import RosinaClaude

/// A host that records calls and returns canned results.
private final class MockHost: ToolHost, @unchecked Sendable {
    var performed: [(tool: String, input: JSONValue)] = []
    var failWith: ToolError?

    func perform(tool: String, input: JSONValue) throws -> JSONValue {
        if let failWith { throw failWith }
        performed.append((tool, input))
        return .object(["ok": .bool(true), "tool": .string(tool)])
    }

    func describe(tool: String, input: JSONValue) -> String { "Would run \(tool)" }
}

private final class Recorder<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [T] = []
    func append(_ value: T) { lock.lock(); storage.append(value); lock.unlock() }
    var values: [T] { lock.lock(); defer { lock.unlock() }; return storage }
}

private func textBlock(_ text: String) -> JSONValue { .object(["type": .string("text"), "text": .string(text)]) }
private func toolUse(_ id: String, _ name: String, _ input: JSONValue) -> JSONValue {
    .object(["type": .string("tool_use"), "id": .string(id), "name": .string(name), "input": input])
}
private func reply(_ content: [JSONValue], stop: String) -> JSONValue {
    .object(["id": .string("msg_1"), "model": .string("claude-opus-5-5"), "role": .string("assistant"),
             "content": .array(content), "stop_reason": .string(stop)])
}

final class JSONValueTests: XCTestCase {
    func testRoundTripAndStableText() throws {
        let value = JSONValue.object(["b": .array([.number(1), .number(2.5), .null, .bool(true)]), "a": .string("x/y")])
        XCTAssertEqual(value.text, #"{"a":"x/y","b":[1,2.5,null,true]}"#)
        XCTAssertEqual(JSONValue.parse(Data(value.text.utf8)), value)
        XCTAssertEqual(value["b"]?.arrayValue?.first?.intValue, 1)
        XCTAssertNil(JSONValue.number(2.5).intValue)
        XCTAssertEqual(JSONValue.int(9_007_199_254).text, "9007199254")
    }
}

final class ToolTests: XCTestCase {
    func testCatalogueIsWellFormedAndHasNoDestructiveTool() {
        let names = RosinaTools.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        for tool in RosinaTools.all {
            XCTAssertEqual(tool.inputSchema["type"]?.stringValue, "object", tool.name)
            XCTAssertEqual(tool.inputSchema["additionalProperties"], .bool(false), tool.name)
            let properties = tool.inputSchema["properties"]?.objectValue ?? [:]
            for required in tool.inputSchema["required"]?.arrayValue ?? [] {
                XCTAssertNotNil(properties[required.stringValue ?? ""], "\(tool.name) requires an undeclared property")
            }
            XCTAssertFalse(tool.description.isEmpty)
        }
        // Nothing can delete, move, rename or overwrite a photograph, or export on its own.
        for forbidden in ["delete", "remove", "trash", "move", "rename", "overwrite", "export_photos", "run_export"] {
            XCTAssertFalse(names.contains { $0.contains(forbidden) }, "unexpected tool containing '\(forbidden)'")
        }
        // Everything that changes edits, ratings, categories or presets needs confirmation.
        for name in ["apply_adjustments", "apply_preset", "apply_retouching", "create_preset", "set_rating", "set_culling_category"] {
            XCTAssertEqual(RosinaTools.definition(name)?.access, .modifies, name)
        }
        XCTAssertEqual(RosinaTools.definition("list_photos")?.access, .read)
        XCTAssertEqual(RosinaTools.definition("prepare_export")?.access, .interface)
    }

    func testDispatcherAsksBeforeModifyingAndNeverRunsDeclinedOrUnknownTools() async {
        let host = MockHost()
        let asked = Recorder<String>()
        let approve = Recorder<Bool>()
        approve.append(false)
        let dispatcher = ToolDispatcher(host: host) { tool, description, _ in
            asked.append("\(tool.name): \(description)")
            return approve.values.last ?? false
        }
        let input = JSONValue.object(["photo_ids": .array([.number(1)]), "rating": .number(5)])

        // Read tools run without asking.
        let read = await dispatcher.execute(name: "list_photos", input: .object([:]))
        XCTAssertFalse(read.isError)
        XCTAssertTrue(asked.values.isEmpty)

        // A declined modification is not performed.
        let declined = await dispatcher.execute(name: "set_rating", input: input)
        XCTAssertFalse(declined.isError)
        XCTAssertTrue(declined.content.contains("declined"))
        XCTAssertEqual(asked.values, ["set_rating: Would run set_rating"])
        XCTAssertEqual(host.performed.map(\.tool), ["list_photos"])

        // An approved one is.
        approve.append(true)
        let approved = await dispatcher.execute(name: "set_rating", input: input)
        XCTAssertEqual(approved.content, #"{"ok":true,"tool":"set_rating"}"#)
        XCTAssertEqual(host.performed.map(\.tool), ["list_photos", "set_rating"])

        // Unknown tools, bad input and host errors come back as errors, not crashes.
        let unknown = await dispatcher.execute(name: "delete_photos", input: input)
        XCTAssertTrue(unknown.isError)
        let badInput = await dispatcher.execute(name: "list_photos", input: .string("nope"))
        XCTAssertTrue(badInput.isError)
        host.failWith = ToolError("No such photograph")
        let failed = await dispatcher.execute(name: "get_photo_metadata", input: .object(["photo_id": .number(9)]))
        XCTAssertTrue(failed.isError)
        XCTAssertTrue(failed.content.contains("No such photograph"))
        XCTAssertEqual(host.performed.count, 2)
    }
}

final class ClaudeAPITests: XCTestCase {
    func testRequestShape() throws {
        let body = ClaudeAPI.requestBody(messages: [.object(["role": .string("user"), "content": .string("Hi")])])
        XCTAssertEqual(body["model"]?.stringValue, "claude-opus-5-5")
        XCTAssertEqual(body["max_tokens"]?.intValue, 16000)
        XCTAssertEqual(body["output_config"]?["effort"]?.stringValue, "medium")
        XCTAssertEqual(body["fallbacks"]?.stringValue, "default")
        XCTAssertNil(body["thinking"])                 // always on for this model; must not be configured
        XCTAssertNil(body["temperature"])              // sampling parameters are rejected
        XCTAssertNil(body["tool_choice"])              // forced tool use is rejected
        XCTAssertEqual(body["system"]?.arrayValue?.first?["cache_control"]?["type"]?.stringValue, "ephemeral")
        let tools = try XCTUnwrap(body["tools"]?.arrayValue)
        XCTAssertEqual(tools.count, RosinaTools.all.count)
        XCTAssertEqual(tools.first?["name"]?.stringValue, "get_session_info")
        XCTAssertNotNil(tools.first?["input_schema"])
        // The cached prefix is byte-stable from request to request.
        XCTAssertEqual(body.text, ClaudeAPI.requestBody(messages: [.object(["role": .string("user"), "content": .string("Hi")])]).text)

        let request = ClaudeAPI.request(body: body, apiKey: "sk-test")
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "server-side-fallback-2026-07-01")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertFalse(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("sk-test"))
    }

    func testErrorMapping() {
        let body = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"bad thing"}}"#.utf8)
        XCTAssertNil(ClaudeAPI.error(status: 200, body: Data()))
        XCTAssertEqual(ClaudeAPI.error(status: 401, body: body), .authentication)
        XCTAssertEqual(ClaudeAPI.error(status: 429, body: body, retryAfter: 7), .rateLimited(retryAfter: 7))
        XCTAssertEqual(ClaudeAPI.error(status: 529, body: body), .overloaded)
        XCTAssertEqual(ClaudeAPI.error(status: 400, body: body), .badRequest("bad thing"))
        XCTAssertEqual(ClaudeAPI.error(status: 500, body: Data()), .server(500, "HTTP 500"))
        XCTAssertTrue(ClaudeError.overloaded.isRetryable)
        XCTAssertTrue(ClaudeError.server(503, "").isRetryable)
        XCTAssertFalse(ClaudeError.badRequest("").isRetryable)
        XCTAssertFalse(ClaudeError.authentication.isRetryable)
    }
}

final class ConversationTests: XCTestCase {
    private func conversation(host: MockHost, approve: Bool, replies: [JSONValue],
                              sent: Recorder<JSONValue>) -> ClaudeConversation {
        let queue = Recorder<Int>()
        let dispatcher = ToolDispatcher(host: host) { _, _, _ in approve }
        return ClaudeConversation(dispatcher: dispatcher) { body in
            sent.append(body)
            let index = queue.values.count
            queue.append(index)
            guard index < replies.count else { throw ClaudeError.malformedResponse }
            return replies[index]
        }
    }

    func testToolLoopSendsAllResultsBackInOneMessageAndKeepsContentVerbatim() async throws {
        let host = MockHost()
        let sent = Recorder<JSONValue>()
        let events = Recorder<ConversationEvent>()
        let thinking = JSONValue.object(["type": .string("thinking"), "thinking": .string(""), "signature": .string("sig")])
        let chat = conversation(host: host, approve: true, replies: [
            reply([thinking, textBlock("Let me look."),
                   toolUse("toolu_1", "get_session_info", .object([:])),
                   toolUse("toolu_2", "set_rating", .object(["photo_ids": .array([.number(3)]), "rating": .number(4)]))],
                  stop: "tool_use"),
            reply([textBlock("Done: rated one photograph 4 stars.")], stop: "end_turn"),
        ], sent: sent)

        try await chat.send("Rate the best one") { events.append($0) }

        XCTAssertEqual(host.performed.map(\.tool), ["get_session_info", "set_rating"])
        XCTAssertEqual(events.values, [
            .assistantText("Let me look."),
            .toolStarted(name: "get_session_info"), .toolFinished(name: "get_session_info", isError: false),
            .toolStarted(name: "set_rating"), .toolFinished(name: "set_rating", isError: false),
            .assistantText("Done: rated one photograph 4 stars."),
        ])

        // user, assistant (tool_use), user (tool_results), assistant (final).
        XCTAssertEqual(chat.messages.count, 4)
        XCTAssertEqual(chat.messages[1]["content"]?.arrayValue?.first, thinking)      // thinking block passed back unchanged
        let results = try XCTUnwrap(chat.messages[2]["content"]?.arrayValue)
        XCTAssertEqual(chat.messages[2]["role"]?.stringValue, "user")
        XCTAssertEqual(results.map { $0["tool_use_id"]?.stringValue }, ["toolu_1", "toolu_2"])
        XCTAssertTrue(results.allSatisfy { $0["type"]?.stringValue == "tool_result" })

        // The second request carried the whole history.
        XCTAssertEqual(sent.values.count, 2)
        XCTAssertEqual(sent.values[1]["messages"]?.arrayValue?.count, 3)
    }

    func testDeclinedConfirmationIsReportedToClaudeAndNothingIsChanged() async throws {
        let host = MockHost()
        let sent = Recorder<JSONValue>()
        let chat = conversation(host: host, approve: false, replies: [
            reply([toolUse("toolu_1", "apply_adjustments",
                           .object(["photo_ids": .array([.number(1)]), "adjustments": .object(["exposure": .number(0.5)])]))],
                  stop: "tool_use"),
            reply([textBlock("Understood, I have left the photograph as it was.")], stop: "end_turn"),
        ], sent: sent)
        try await chat.send("Brighten it") { _ in }
        XCTAssertTrue(host.performed.isEmpty)
        let result = try XCTUnwrap(chat.messages[2]["content"]?.arrayValue?.first)
        XCTAssertTrue(result["content"]?.stringValue?.contains("declined") ?? false)
        XCTAssertNil(result["is_error"])
    }

    func testRefusalTruncationPauseAndFailure() async throws {
        let sent = Recorder<JSONValue>()
        let events = Recorder<ConversationEvent>()

        let refused = conversation(host: MockHost(), approve: true,
                                   replies: [reply([], stop: "refusal")], sent: sent)
        try await refused.send("x") { events.append($0) }
        XCTAssertEqual(events.values, [.refused])
        XCTAssertEqual(refused.messages.count, 2)          // history stays alternating and valid

        let cut = conversation(host: MockHost(), approve: true,
                               replies: [reply([textBlock("Part of an ans")], stop: "max_tokens")], sent: sent)
        let cutEvents = Recorder<ConversationEvent>()
        try await cut.send("x") { cutEvents.append($0) }
        XCTAssertEqual(cutEvents.values, [.assistantText("Part of an ans"), .truncated])

        let paused = conversation(host: MockHost(), approve: true, replies: [
            reply([textBlock("Working")], stop: "pause_turn"), reply([textBlock("Finished")], stop: "end_turn"),
        ], sent: sent)
        try await paused.send("x") { _ in }
        XCTAssertEqual(paused.messages.count, 3)

        // A failed request leaves the history exactly as it was.
        let failing = conversation(host: MockHost(), approve: true, replies: [], sent: sent)
        do {
            try await failing.send("x") { _ in }
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(failing.messages.isEmpty)
        }
    }

    func testRunawayToolLoopIsStopped() async throws {
        let host = MockHost()
        let looping = reply([toolUse("toolu_x", "get_session_info", .object([:]))], stop: "tool_use")
        let chat = conversation(host: host, approve: true,
                                replies: Array(repeating: looping, count: 6) + [reply([textBlock("Stopping.")], stop: "end_turn")],
                                sent: Recorder<JSONValue>())
        chat.maximumToolRounds = 3
        try await chat.send("x") { _ in }
        XCTAssertEqual(host.performed.count, 3)            // further calls were refused, not executed
    }
}

final class MCPServerTests: XCTestCase {
    private func server(host: MockHost = MockHost(), approve: Bool = false) -> MCPServer {
        MCPServer(dispatcher: ToolDispatcher(host: host) { _, _, _ in approve })
    }
    private func send(_ server: MCPServer, _ json: String) async -> JSONValue? {
        await server.handle(Data(json.utf8))
    }

    func testHandshakeListingAndCalls() async throws {
        let host = MockHost()
        let mcp = server(host: host)
        let initialised = await send(mcp, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{}}}"#)
        XCTAssertEqual(initialised?["result"]?["protocolVersion"]?.stringValue, "2025-03-26")
        XCTAssertEqual(initialised?["result"]?["serverInfo"]?["name"]?.stringValue, "rosina")
        XCTAssertNotNil(initialised?["result"]?["capabilities"]?["tools"])

        let notification = await send(mcp, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        XCTAssertNil(notification)                          // notifications get no reply

        let list = await send(mcp, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let tools = try XCTUnwrap(list?["result"]?["tools"]?.arrayValue)
        XCTAssertEqual(tools.count, RosinaTools.all.count)
        XCTAssertNotNil(tools.first?["inputSchema"])
        XCTAssertTrue(tools.allSatisfy { $0["annotations"]?["destructiveHint"] == .bool(false) })

        let call = await send(mcp, #"{"jsonrpc":"2.0","id":"abc","method":"tools/call","params":{"name":"list_photos","arguments":{"limit":5}}}"#)
        XCTAssertEqual(call?["id"]?.stringValue, "abc")
        XCTAssertEqual(call?["result"]?["isError"], .bool(false))
        XCTAssertEqual(host.performed.first?.input["limit"]?.intValue, 5)

        // Modifying tools go through the confirmation gate (declined here).
        let modify = await send(mcp, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"set_rating","arguments":{"photo_ids":[1],"rating":5}}}"#)
        XCTAssertTrue(modify?["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue?.contains("declined") ?? false)
        XCTAssertEqual(host.performed.count, 1)
    }

    func testProtocolErrors() async {
        let mcp = server()
        let garbage = await send(mcp, "not json")
        XCTAssertEqual(garbage?["error"]?["code"]?.intValue, -32700)
        let unknown = await send(mcp, #"{"jsonrpc":"2.0","id":4,"method":"resources/list"}"#)
        XCTAssertEqual(unknown?["error"]?["code"]?.intValue, -32601)
        let noName = await send(mcp, #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{}}"#)
        XCTAssertEqual(noName?["error"]?["code"]?.intValue, -32602)
        let ping = await send(mcp, #"{"jsonrpc":"2.0","id":6,"method":"ping"}"#)
        XCTAssertEqual(ping?["result"], .object([:]))
    }
}
