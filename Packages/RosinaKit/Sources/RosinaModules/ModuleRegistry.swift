import Foundation

/// Describes one Rosina module and the development phase that delivers it.
///
/// This registry is the single source of truth the interface uses to show
/// which workspaces are available. A module that is not yet built is shown as
/// "planned"; it never presents controls that do nothing.
public struct ModuleDescriptor: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable {
        case available
        case planned
    }

    public let id: String
    public let name: String
    public let summary: String
    public let phase: Int
    public let status: Status
}

public enum ModuleRegistry {
    public static let all: [ModuleDescriptor] = [
        .init(id: "library", name: "Library",
              summary: "Import, catalogue, browse, rate, label, search and filter photographs.",
              phase: 1, status: .available),
        .init(id: "catalogue", name: "Catalogue Database",
              summary: "Persistent SQLite catalogue of photograph references and metadata.",
              phase: 1, status: .available),
        .init(id: "raw", name: "RAW Processing",
              summary: "RAW decoding through Apple's RAW engine. A LibRaw decoder is still to come.",
              phase: 2, status: .available),
        .init(id: "rendering", name: "Image Rendering",
              summary: "GPU-accelerated Core Image non-destructive rendering pipeline.",
              phase: 2, status: .available),
        .init(id: "develop", name: "Develop",
              summary: "Non-destructive adjustments, colour, detail, optics, crop, masking and history.",
              phase: 2, status: .available),
        .init(id: "export", name: "Export",
              summary: "JPEG, TIFF, PNG export with colour spaces, naming templates, watermark and batches.",
              phase: 2, status: .available),
        .init(id: "culling", name: "Assisted Culling",
              summary: "Sharpness, eyes, exposure and burst analysis with ranked recommendations.",
              phase: 3, status: .available),
        .init(id: "ai-models", name: "AI Model Manager",
              summary: "Tiled processing, model discovery and Core ML loading. No custom-trained model ships yet.",
              phase: 4, status: .available),
        .init(id: "portrait", name: "Portrait AI",
              summary: "Natural skin retouching that preserves identity and texture.",
              phase: 4, status: .available),
        .init(id: "hair", name: "Hair AI",
              summary: "Flyaway removal around the head outline that leaves the hairstyle itself alone.",
              phase: 5, status: .available),
        .init(id: "fabric", name: "Fabric AI",
              summary: "Wrinkle and fold reduction that preserves fabric texture. No straightening or reshaping.",
              phase: 6, status: .available),
        .init(id: "claude", name: "Claude Integration",
              summary: "Optional assistant and MCP server with confirmation for every change.",
              phase: 7, status: .available),
        .init(id: "magic", name: "Magic Studio",
              summary: "Object and dust removal, background removal, replacement and blur, subject light. No generative fill.",
              phase: 8, status: .available),
        .init(id: "presets", name: "Presets",
              summary: "Create, import, organise and apply presets; reference matching.",
              phase: 8, status: .available),
    ]

    public static func descriptor(id: String) -> ModuleDescriptor? {
        all.first { $0.id == id }
    }
}
