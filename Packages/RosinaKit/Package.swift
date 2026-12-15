// swift-tools-version:5.9
import PackageDescription

// RosinaKit holds every non-UI module of Rosina. The app target (Rosina.xcodeproj)
// links these libraries. Modules are kept independent so each can be built and
// tested on its own.
let package = Package(
    name: "RosinaKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RosinaCatalogue", targets: ["RosinaCatalogue"]),
        .library(name: "RosinaLibrary", targets: ["RosinaLibrary"]),
        .library(name: "RosinaModules", targets: ["RosinaModules"]),
        .library(name: "RosinaDevelop", targets: ["RosinaDevelop"]),
        .library(name: "RosinaRender", targets: ["RosinaRender"]),
        .executable(name: "rosina-flyaway-test", targets: ["rosina-flyaway-test"]),
        .executable(name: "rosina-photo-test", targets: ["rosina-photo-test"]),
        .library(name: "RosinaExport", targets: ["RosinaExport"]),
        .library(name: "RosinaCulling", targets: ["RosinaCulling"]),
        .library(name: "RosinaPresets", targets: ["RosinaPresets"]),
        .library(name: "RosinaClaude", targets: ["RosinaClaude"]),
        .library(name: "RosinaAIModels", targets: ["RosinaAIModels"]),
        .library(name: "RosinaPlugins", targets: ["RosinaPlugins"]),
        .library(name: "RosinaOutput", targets: ["RosinaOutput"]),
        .library(name: "RosinaAssistant", targets: ["RosinaAssistant"]),
        .executable(name: "rosina-mcp", targets: ["rosina-mcp"]),
    ],
    targets: [
        // System SQLite (ships with macOS; libsqlite3-dev on Linux for CI).
        .systemLibrary(name: "CSQLite", providers: [.apt(["libsqlite3-dev"])]),

        // Catalogue Database: SQLite schema, records, queries.
        .target(name: "RosinaCatalogue", dependencies: ["CSQLite"]),

        // Library: file-type detection, folder scanning, import, metadata, thumbnails.
        .target(name: "RosinaLibrary", dependencies: ["RosinaCatalogue", "RosinaExport"]),

        // Registry describing every Rosina module and its build phase.
        .target(name: "RosinaModules"),

        // Develop: non-destructive edit model, colour maths, curves, geometry, masks, history.
        .target(name: "RosinaDevelop"),

        // Image Rendering + RAW Processing: Core Image pipeline (Apple platforms only).
        .target(name: "RosinaRender", dependencies: ["RosinaDevelop"]),

        // Export: naming templates, overwrite safety, JPEG/TIFF/PNG writer.
        .target(name: "RosinaExport", dependencies: ["RosinaRender", "RosinaDevelop", "RosinaCatalogue"]),

        // Assisted Culling: image analysis, scoring, grouping, categories, recommendations.
        .target(name: "RosinaCulling"),
        .testTarget(name: "RosinaCullingTests", dependencies: ["RosinaCulling"]),

        // Presets: presets with strength, built-in looks, XMP import, reference matching.
        .target(name: "RosinaPresets", dependencies: ["RosinaDevelop"]),
        .testTarget(name: "RosinaPresetsTests", dependencies: ["RosinaPresets", "RosinaDevelop"]),

        // Claude Integration: approved tools, confirmation gate, Messages API client, MCP server.
        .target(name: "RosinaClaude"),
        .testTarget(name: "RosinaClaudeTests", dependencies: ["RosinaClaude"]),

        // Connects Claude's tools to the catalogue; the MCP server executable.
        .target(name: "RosinaAssistant",
                dependencies: ["RosinaCatalogue", "RosinaClaude", "RosinaCulling", "RosinaDevelop", "RosinaPresets"]),
        .executableTarget(name: "rosina-mcp",
                          dependencies: ["RosinaAssistant", "RosinaCatalogue", "RosinaClaude", "RosinaPresets"]),
        // Tries flyaway removal on the user's own photographs (macOS).
        .executableTarget(name: "rosina-flyaway-test", dependencies: ["RosinaRender", "RosinaDevelop"]),
        // Runs every tool on the user's own photographs and saves the results (macOS).
        .executableTarget(name: "rosina-photo-test",
                          dependencies: ["RosinaRender", "RosinaDevelop", "RosinaPresets", "RosinaCulling"]),
        .testTarget(name: "RosinaAssistantTests",
                    dependencies: ["RosinaAssistant", "RosinaCatalogue", "RosinaClaude", "RosinaCulling", "RosinaDevelop",
                                   "RosinaPresets"]),

        // AI Model Manager: tiled processing, model discovery and versions, Core ML loading.
        .target(name: "RosinaAIModels"),
        .testTarget(name: "RosinaAIModelsTests", dependencies: ["RosinaAIModels"]),

        // Plugins: plugin registry, Edit In (external editors), Pixieset delivery.
        .target(name: "RosinaPlugins", dependencies: ["RosinaCatalogue", "RosinaExport"]),
        .testTarget(name: "RosinaPluginsTests", dependencies: ["RosinaPlugins", "RosinaCatalogue", "RosinaExport"]),

        // Output modules: print, book, slideshow and web layouts; GPS; PDF and gallery writers.
        .target(name: "RosinaOutput", dependencies: ["RosinaCatalogue", "RosinaDevelop", "RosinaRender", "RosinaExport"]),
        .testTarget(name: "RosinaOutputTests", dependencies: ["RosinaOutput", "RosinaCatalogue"]),

        .testTarget(name: "RosinaDevelopTests", dependencies: ["RosinaDevelop"]),
        .testTarget(name: "RosinaRenderTests", dependencies: ["RosinaRender", "RosinaDevelop"]),
        .testTarget(name: "RosinaExportTests", dependencies: ["RosinaExport", "RosinaCatalogue"]),
        .testTarget(name: "RosinaCatalogueTests", dependencies: ["RosinaCatalogue"]),
        .testTarget(name: "RosinaLibraryTests", dependencies: ["RosinaLibrary", "RosinaCatalogue"]),
    ],
    swiftLanguageVersions: [.v5]
)
