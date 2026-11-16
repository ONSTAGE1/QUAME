// swift-tools-version:5.9
import PackageDescription

// QuameKit holds every non-UI module of QUAME. The app target (QUAME.xcodeproj)
// links these libraries. Modules are kept independent so each can be built and
// tested on its own.
let package = Package(
    name: "QuameKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "QuameCatalogue", targets: ["QuameCatalogue"]),
        .library(name: "QuameLibrary", targets: ["QuameLibrary"]),
        .library(name: "QuameModules", targets: ["QuameModules"]),
        .library(name: "QuameDevelop", targets: ["QuameDevelop"]),
        .library(name: "QuameRender", targets: ["QuameRender"]),
        .library(name: "QuameExport", targets: ["QuameExport"]),
        .library(name: "QuameCulling", targets: ["QuameCulling"]),
        .library(name: "QuamePresets", targets: ["QuamePresets"]),
        .library(name: "QuameClaude", targets: ["QuameClaude"]),
        .library(name: "QuameAIModels", targets: ["QuameAIModels"]),
        .library(name: "QuameAssistant", targets: ["QuameAssistant"]),
        .executable(name: "quame-mcp", targets: ["quame-mcp"]),
    ],
    targets: [
        // System SQLite (ships with macOS; libsqlite3-dev on Linux for CI).
        .systemLibrary(name: "CSQLite", providers: [.apt(["libsqlite3-dev"])]),

        // Catalogue Database: SQLite schema, records, queries.
        .target(name: "QuameCatalogue", dependencies: ["CSQLite"]),

        // Library: file-type detection, folder scanning, import, metadata, thumbnails.
        .target(name: "QuameLibrary", dependencies: ["QuameCatalogue"]),

        // Registry describing every QUAME module and its build phase.
        .target(name: "QuameModules"),

        // Develop: non-destructive edit model, colour maths, curves, geometry, masks, history.
        .target(name: "QuameDevelop"),

        // Image Rendering + RAW Processing: Core Image pipeline (Apple platforms only).
        .target(name: "QuameRender", dependencies: ["QuameDevelop"]),

        // Export: naming templates, overwrite safety, JPEG/TIFF/PNG writer.
        .target(name: "QuameExport", dependencies: ["QuameRender", "QuameDevelop", "QuameCatalogue"]),

        // Assisted Culling: image analysis, scoring, grouping, categories, recommendations.
        .target(name: "QuameCulling"),
        .testTarget(name: "QuameCullingTests", dependencies: ["QuameCulling"]),

        // Presets: presets with strength, built-in looks, XMP import, reference matching.
        .target(name: "QuamePresets", dependencies: ["QuameDevelop"]),
        .testTarget(name: "QuamePresetsTests", dependencies: ["QuamePresets", "QuameDevelop"]),

        // Claude Integration: approved tools, confirmation gate, Messages API client, MCP server.
        .target(name: "QuameClaude"),
        .testTarget(name: "QuameClaudeTests", dependencies: ["QuameClaude"]),

        // Connects Claude's tools to the catalogue; the MCP server executable.
        .target(name: "QuameAssistant",
                dependencies: ["QuameCatalogue", "QuameClaude", "QuameCulling", "QuameDevelop", "QuamePresets"]),
        .executableTarget(name: "quame-mcp",
                          dependencies: ["QuameAssistant", "QuameCatalogue", "QuameClaude", "QuamePresets"]),
        .testTarget(name: "QuameAssistantTests",
                    dependencies: ["QuameAssistant", "QuameCatalogue", "QuameClaude", "QuameCulling", "QuameDevelop",
                                   "QuamePresets"]),

        // AI Model Manager: tiled processing, model discovery and versions, Core ML loading.
        .target(name: "QuameAIModels"),
        .testTarget(name: "QuameAIModelsTests", dependencies: ["QuameAIModels"]),

        .testTarget(name: "QuameDevelopTests", dependencies: ["QuameDevelop"]),
        .testTarget(name: "QuameExportTests", dependencies: ["QuameExport", "QuameCatalogue"]),
        .testTarget(name: "QuameCatalogueTests", dependencies: ["QuameCatalogue"]),
        .testTarget(name: "QuameLibraryTests", dependencies: ["QuameLibrary", "QuameCatalogue"]),
    ],
    swiftLanguageVersions: [.v5]
)
