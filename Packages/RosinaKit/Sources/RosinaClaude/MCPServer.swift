import Foundation

/// A Model Context Protocol server exposing Rosina's approved tools over
/// JSON-RPC 2.0 (one JSON message per line on standard input and output).
///
/// It serves external Claude clients such as Claude Desktop or Claude Code.
/// The same `ToolDispatcher` gate applies: tools that modify anything go
/// through the confirmation callback.
public final class MCPServer: @unchecked Sendable {
    public static let protocolVersion = "2025-06-18"
    private let dispatcher: ToolDispatcher
    private let serverVersion: String

    public init(dispatcher: ToolDispatcher, serverVersion: String = "0.1.0") {
        self.dispatcher = dispatcher
        self.serverVersion = serverVersion
    }

    private func response(id: JSONValue, result: JSONValue) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": id, "result": result])
    }

    private func failure(id: JSONValue, code: Int, message: String) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": id,
                 "error": .object(["code": .number(Double(code)), "message": .string(message)])])
    }

    /// Handles one incoming message. Returns the reply, or `nil` for notifications.
    public func handle(_ data: Data) async -> JSONValue? {
        guard let message = JSONValue.parse(data), message.objectValue != nil else {
            return failure(id: .null, code: -32700, message: "Parse error")
        }
        guard let method = message["method"]?.stringValue else {
            return message["id"].map { failure(id: $0, code: -32600, message: "Invalid request") }
        }
        // Notifications have no id and get no reply.
        guard let id = message["id"], id != .null else { return nil }
        let params = message["params"] ?? .object([:])

        switch method {
        case "initialize":
            return response(id: id, result: .object([
                "protocolVersion": .string(params["protocolVersion"]?.stringValue ?? Self.protocolVersion),
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string("rosina"), "version": .string(serverVersion)]),
                "instructions": .string("Rosina photo catalogue. Read tools answer directly. Tools that change edits, ratings, categories or presets are not applied by this server: they are queued and must be approved by the user inside the Rosina application. No tool can delete or modify an original photograph."),
            ]))
        case "ping":
            return response(id: id, result: .object([:]))
        case "tools/list":
            return response(id: id, result: .object(["tools": .array(RosinaTools.all.map { tool in
                .object(["name": .string(tool.name), "description": .string(tool.description),
                         "inputSchema": tool.inputSchema,
                         "annotations": .object(["readOnlyHint": .bool(tool.access == .read),
                                                 "destructiveHint": .bool(false)])])
            })]))
        case "tools/call":
            guard let name = params["name"]?.stringValue else {
                return failure(id: id, code: -32602, message: "Missing tool name")
            }
            let outcome = await dispatcher.execute(name: name, input: params["arguments"] ?? .object([:]))
            return response(id: id, result: .object([
                "content": .array([.object(["type": .string("text"), "text": .string(outcome.content)])]),
                "isError": .bool(outcome.isError),
            ]))
        default:
            return failure(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }
}
