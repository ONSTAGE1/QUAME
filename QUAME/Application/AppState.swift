import SwiftUI
import QuameModules

/// The ten QUAME workspaces shown in the navigation sidebar.
enum Workspace: String, CaseIterable, Identifiable {
    case library, develop, culling, portrait, hair, fabric, magic, presets, export, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .library: return "Library"
        case .develop: return "Develop"
        case .culling: return "Assisted Culling"
        case .portrait: return "Portrait AI"
        case .hair: return "Hair AI"
        case .fabric: return "Fabric AI"
        case .magic: return "Magic Studio"
        case .presets: return "Presets"
        case .export: return "Export"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .library: return "photo.on.rectangle.angled"
        case .develop: return "slider.horizontal.3"
        case .culling: return "checkmark.seal"
        case .portrait: return "person.crop.square"
        case .hair: return "scribble.variable"
        case .fabric: return "tshirt"
        case .magic: return "wand.and.stars"
        case .presets: return "square.stack.3d.up"
        case .export: return "square.and.arrow.up"
        case .settings: return "gearshape"
        }
    }

    /// The module that backs this workspace. `nil` for Settings, which is built in.
    var module: ModuleDescriptor? {
        self == .settings ? nil : ModuleRegistry.descriptor(id: rawValue)
    }

    /// Workspaces that change a photograph's edit settings (and so support undo).
    var editsPhotographs: Bool {
        switch self {
        case .develop, .portrait, .hair, .fabric, .magic, .presets: return true
        default: return false
        }
    }

    var isAvailable: Bool {
        module.map { $0.status == .available } ?? true
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var workspace: Workspace = .library
    /// Whether the optional Claude panel is open.
    @Published var showClaude = false
}

/// Locations of everything QUAME stores. All of it is inside the user's
/// Application Support folder; QUAME never writes beside original photographs.
enum AppPaths {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("QUAME", isDirectory: true)
    }
    static var catalogueURL: URL { supportDirectory.appendingPathComponent("Catalogue.sqlite") }
    static var presetsURL: URL { supportDirectory.appendingPathComponent("Presets.json") }
    static var modelsDirectory: URL { supportDirectory.appendingPathComponent("Models", isDirectory: true) }
    static var thumbnailDirectory: URL {
        supportDirectory.appendingPathComponent("Thumbnails", isDirectory: true)
    }
}
