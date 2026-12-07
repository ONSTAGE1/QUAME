import SwiftUI
import RosinaModules

/// The ten Rosina workspaces (modules), chosen in the module picker.
enum Workspace: String, CaseIterable, Identifiable {
    case library, develop, culling, portrait, hair, fabric, magic, map, book, slideshow, print, web, presets, export, settings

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
        case .map: return "Map"
        case .book: return "Book"
        case .slideshow: return "Slideshow"
        case .print: return "Print"
        case .web: return "Web"
        case .presets: return "Presets"
        case .export: return "Export"
        case .settings: return "Settings"
        }
    }

    /// The name shown in the module picker.
    var moduleName: String {
        switch self {
        case .culling: return "Cull"
        case .portrait: return "Portrait"
        case .hair: return "Hair"
        case .fabric: return "Fabric"
        case .magic: return "Magic"
        default: return title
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
        case .map: return "map"
        case .book: return "book"
        case .slideshow: return "play.rectangle"
        case .print: return "printer"
        case .web: return "globe"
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

    /// Modules laid out with left and right panels around the photograph.
    var hasSidePanels: Bool {
        switch self {
        case .export, .settings: return false
        default: return true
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
    /// Side panels and filmstrip, hidden with Tab (both side panels), F7
    /// (left), F8 (right) and F6 (filmstrip) for a larger view.
    @Published var showLeftPanel = true
    @Published var showRightPanel = true
    @Published var showFilmstrip = true
    /// The Copy Settings / Sync Settings sheet, when open.
    @Published var settingsSheet: SettingsGroupsSheet.Mode?

    func toggleSidePanels() {
        let show = !(showLeftPanel || showRightPanel)
        showLeftPanel = show
        showRightPanel = show
    }
}

/// Locations of everything Rosina stores. All of it is inside the user's
/// Application Support folder; Rosina never writes beside original photographs.
enum AppPaths {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Rosina", isDirectory: true)
    }
    static var catalogueURL: URL { supportDirectory.appendingPathComponent("Catalogue.sqlite") }
    static var presetsURL: URL { supportDirectory.appendingPathComponent("Presets.json") }
    static var modelsDirectory: URL { supportDirectory.appendingPathComponent("Models", isDirectory: true) }
    static var pluginsURL: URL { supportDirectory.appendingPathComponent("Plugins.json") }
    /// Copies made for other apps ("Edit In"). These are new files, visible to
    /// the user, and are added to the catalogue.
    static var editsDirectory: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        return pictures.appendingPathComponent("Rosina Edits", isDirectory: true)
    }
    /// Upload folders prepared for delivery services.
    static var deliveryDirectory: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        return pictures.appendingPathComponent("Rosina Deliveries", isDirectory: true)
    }
    static var thumbnailDirectory: URL {
        supportDirectory.appendingPathComponent("Thumbnails", isDirectory: true)
    }
}
