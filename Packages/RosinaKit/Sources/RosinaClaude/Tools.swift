import Foundation

/// What a tool is allowed to do, which decides whether the user is asked first.
public enum ToolAccess: String, Sendable {
    /// Reads information. Never changes anything.
    case read
    /// Changes only what Rosina is showing (the selection, the export form).
    case interface
    /// Changes edits, ratings, categories or presets. Always needs the
    /// user's confirmation.
    case modifies
}

public struct ToolDefinition: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: JSONValue
    public let access: ToolAccess
}

public struct ToolError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Performs approved Rosina functions. Implemented by the application.
public protocol ToolHost: AnyObject {
    func perform(tool: String, input: JSONValue) throws -> JSONValue
    /// A plain-language description of what a call would do, shown to the
    /// user when asking for confirmation.
    func describe(tool: String, input: JSONValue) -> String
}

/// The complete list of Rosina functions Claude may use. There is
/// deliberately no tool that deletes, moves or overwrites a photograph.
public enum RosinaTools {
    private static func schema(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        .object(["type": .string("object"), "properties": .object(properties),
                 "required": .array(required.map(JSONValue.string)), "additionalProperties": .bool(false)])
    }
    private static func string(_ description: String, options: [String]? = nil) -> JSONValue {
        var object: [String: JSONValue] = ["type": .string("string"), "description": .string(description)]
        if let options { object["enum"] = .array(options.map(JSONValue.string)) }
        return .object(object)
    }
    private static func number(_ description: String) -> JSONValue {
        .object(["type": .string("number"), "description": .string(description)])
    }
    private static func integer(_ description: String) -> JSONValue {
        .object(["type": .string("integer"), "description": .string(description)])
    }
    private static let photoIDs = JSONValue.object([
        "type": .string("array"), "items": .object(["type": .string("integer")]),
        "description": .string("Photograph ids, as returned by list_photos."),
    ])
    private static let adjustments = JSONValue.object([
        "type": .string("object"), "additionalProperties": .object(["type": .string("number")]),
        "description": .string("Adjustment id to value, e.g. {\"exposure\": 0.3, \"contrast\": 15}. Use ids and ranges from list_adjustments."),
    ])
    private static func tool(_ name: String, _ access: ToolAccess, _ description: String,
                             _ schema: JSONValue) -> ToolDefinition {
        ToolDefinition(name: name, description: description, inputSchema: schema, access: access)
    }

    public static let issues = ["closed_eyes", "out_of_focus", "motion_blur", "overexposed", "underexposed"]
    public static let categories = ["select", "excellent", "review", "duplicate", "reject"]

    public static let all: [ToolDefinition] = [
        tool("get_session_info", .read,
             "Summarises the catalogue: photograph count, folders, cameras, capture date range, how many are rated, edited and analysed, and culling category counts. Call this first to orient yourself.",
             schema([:])),
        tool("list_photos", .read,
             "Lists photographs with their id, file name, rating, colour label, camera, lens, exposure settings, culling score, category and flags. Filter to keep results small.",
             schema(["folder": string("Only photographs in this folder path."),
                     "min_rating": integer("Minimum star rating, 0-5."),
                     "category": string("Only this culling category.", options: categories),
                     "min_score": number("Minimum culling quality score, 0-100."),
                     "has_faces": .object(["type": .string("boolean"), "description": .string("Only photographs with (true) or without (false) detected faces.")]),
                     "sort": string("Order of results.", options: ["score", "capture_date", "rating"]),
                     "limit": integer("Maximum results, default 50, at most 200.")])),
        tool("get_photo_metadata", .read,
             "Returns everything Rosina knows about one photograph: file, camera, lens, exposure, dimensions, rating, current edit settings, and the culling analysis with its score breakdown.",
             schema(["photo_id": integer("The photograph id.")], required: ["photo_id"])),
        tool("get_image_statistics", .read,
             "Measures one photograph's tone and colour on the user's Mac: mean brightness, contrast, black and white points, saturation, and average colour overall, in the shadows and in the highlights. Only these numbers are returned; the image itself is never sent. Use it to explain exposure or colour problems, or to design a grade.",
             schema(["photo_id": integer("The photograph id.")], required: ["photo_id"])),
        tool("find_photos_with_issue", .read,
             "Finds analysed photographs flagged with a technical issue.",
             schema(["issue": string("The issue to look for.", options: issues),
                     "limit": integer("Maximum results, default 100.")], required: ["issue"])),
        tool("get_culling_recommendations", .read,
             "Returns Rosina's automatic selection, best first. 'best' picks the strongest N photographs preferring one frame per burst; 'above_score' returns everything at or above a score; 'best_of_bursts' returns the best frame of each burst.",
             schema(["kind": string("Which recommendation.", options: ["best", "above_score", "best_of_bursts"]),
                     "count": integer("For 'best': how many photographs."),
                     "score": number("For 'above_score': the minimum score, 0-100.")], required: ["kind"])),
        tool("list_adjustments", .read,
             "Lists every editing adjustment with its id, name, minimum, maximum and default. Read this before proposing adjustments or presets.",
             schema([:])),
        tool("list_presets", .read, "Lists the available presets with their category and the adjustments each one sets.",
             schema(["category": string("Only this category.")])),
        tool("select_photos", .interface,
             "Selects photographs in Rosina so the user can see and act on them. Changes nothing else.",
             schema(["photo_ids": photoIDs], required: ["photo_ids"])),
        tool("prepare_export", .interface,
             "Fills in Rosina's export form. Nothing is exported until the user presses Export themselves.",
             schema(["format": string("File format.", options: ["jpeg", "tiff", "png"]),
                     "quality": number("JPEG quality, 0.3-1."),
                     "long_edge": integer("Longest edge in pixels; 0 for full resolution."),
                     "color_space": string("Colour space.", options: ["sRGB", "adobeRGB", "proPhotoRGB"]),
                     "naming_template": string("File naming template, e.g. \"{name}\" or \"Wedding-{seq}\"."),
                     "watermark_text": string("Watermark text; empty for none.")])),
        tool("apply_adjustments", .modifies,
             "Applies editing adjustments to photographs as a non-destructive, undoable edit. The user is asked to confirm first. Adjustments not mentioned are left unchanged.",
             schema(["photo_ids": photoIDs, "adjustments": adjustments,
                     "reason": string("One sentence explaining the edit, shown to the user.")],
                    required: ["photo_ids", "adjustments"])),
        tool("apply_preset", .modifies,
             "Applies a preset to photographs as a non-destructive, undoable edit. The user is asked to confirm first.",
             schema(["photo_ids": photoIDs, "preset": string("The preset's name, from list_presets."),
                     "strength": number("0-1.5; 1 applies the preset as saved.")], required: ["photo_ids", "preset"])),
        tool("apply_retouching", .modifies,
             "Applies portrait, hair or fabric retouching strengths (0-100) to photographs, non-destructively. The user is asked to confirm first. Use modest values; natural results usually sit between 20 and 50.",
             schema(["photo_ids": photoIDs,
                     "settings": .object(["type": .string("object"), "additionalProperties": .object(["type": .string("number")]),
                                          "description": .string("Retouch id to strength, e.g. {\"portrait.skinSmoothing\": 30, \"portrait.blemishRemoval\": 40}. Valid ids: portrait.skinSmoothing, portrait.blemishRemoval, portrait.underEye, portrait.shineReduction, portrait.eyeEnhancement, portrait.teethWhitening, portrait.lipEnhancement, portrait.skinTone, portrait.faceDetail, hair.flyawayRemoval, hair.eyebrowStrays, hair.facialHair, fabric.wrinkleReduction.")])],
                    required: ["photo_ids", "settings"])),
        tool("create_preset", .modifies,
             "Saves a new preset from a set of adjustments. The user is asked to confirm first.",
             schema(["name": string("The preset's name."),
                     "category": string("Category.", options: ["portrait", "fashion", "wedding", "commercial", "editorial", "studio", "lifestyle", "film"]),
                     "adjustments": adjustments], required: ["name", "category", "adjustments"])),
        tool("set_rating", .modifies, "Sets the star rating of photographs. The user is asked to confirm first.",
             schema(["photo_ids": photoIDs, "rating": integer("0-5 stars.")], required: ["photo_ids", "rating"])),
        tool("set_culling_category", .modifies,
             "Moves photographs to a culling category as the user's own decision. 'reject' only labels a photograph; nothing is deleted. The user is asked to confirm first.",
             schema(["photo_ids": photoIDs, "category": string("The category.", options: categories)],
                    required: ["photo_ids", "category"])),
    ]

    public static func definition(_ name: String) -> ToolDefinition? { all.first { $0.name == name } }
}

/// The outcome of one tool call, ready to send back to Claude.
public struct ToolOutcome: Equatable, Sendable {
    public var content: String
    public var isError: Bool
}

/// Runs tool calls against the host, asking for confirmation where required.
public final class ToolDispatcher: @unchecked Sendable {
    public typealias Confirmation = @Sendable (_ tool: ToolDefinition, _ description: String, _ input: JSONValue) async -> Bool

    private let host: ToolHost
    private let confirm: Confirmation

    /// - Parameter confirm: called before every tool whose access is
    ///   `.modifies`; return `true` only if the user approved.
    public init(host: ToolHost, confirm: @escaping Confirmation) {
        self.host = host
        self.confirm = confirm
    }

    public func execute(name: String, input: JSONValue) async -> ToolOutcome {
        guard let definition = RosinaTools.definition(name) else {
            return ToolOutcome(content: "Unknown tool: \(name). Only Rosina's approved tools are available.", isError: true)
        }
        guard input.objectValue != nil else {
            return ToolOutcome(content: "The input for \(name) must be a JSON object.", isError: true)
        }
        if definition.access == .modifies {
            let description = host.describe(tool: name, input: input)
            guard await confirm(definition, description, input) else {
                return ToolOutcome(content: "The user declined this action. Nothing was changed. Do not retry it unless the user asks.",
                                   isError: false)
            }
        }
        do {
            return ToolOutcome(content: try host.perform(tool: name, input: input).text, isError: false)
        } catch {
            return ToolOutcome(content: "Error: \(error)", isError: true)
        }
    }
}
