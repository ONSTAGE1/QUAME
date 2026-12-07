import Foundation
import RosinaAssistant
import RosinaCatalogue
import RosinaClaude
import RosinaPresets

// Rosina's MCP server. An MCP client (Claude Desktop, Claude Code, ...) starts
// this program and exchanges one JSON-RPC message per line over standard
// input and output.
//
//   rosina-mcp [path to Catalogue.sqlite]
//
// Read tools answer from the catalogue. Tools that would change anything are
// queued for approval inside the Rosina application; this program never
// applies them and cannot touch an original photograph.

let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Rosina", isDirectory: true)
let cataloguePath = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : support.appendingPathComponent("Catalogue.sqlite")

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("rosina-mcp: \(message)\n".utf8))
    exit(1)
}

guard FileManager.default.fileExists(atPath: cataloguePath.path) else {
    fail("no catalogue at \(cataloguePath.path). Open Rosina and import photographs first.")
}
let catalogue: Catalogue
do { catalogue = try Catalogue(url: cataloguePath) } catch { fail("cannot open the catalogue: \(error)") }

let base = AssistantHost(catalogue: catalogue, presetsURL: support.appendingPathComponent("Presets.json"))
#if canImport(ImageIO)
base.statistics = { ImageStatistics.measure(url: $0) }
#endif
// Confirmation is handled by queueing, so the dispatcher's own gate always passes.
let dispatcher = ToolDispatcher(host: QueueingHost(base: base, catalogue: catalogue)) { _, _, _ in true }
let server = MCPServer(dispatcher: dispatcher)

while let line = readLine(strippingNewline: true) {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty { continue }
    if let reply = await server.handle(Data(trimmed.utf8)) {
        FileHandle.standardOutput.write(Data((reply.text + "\n").utf8))
    }
}
