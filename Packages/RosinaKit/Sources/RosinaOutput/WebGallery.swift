import Foundation

/// A self-contained web gallery: one index page with thumbnails that open the
/// large photographs. No scripts, no tracking, nothing loaded from elsewhere.
public struct WebGallerySettings: Codable, Equatable, Sendable {
    public var title = "Gallery"
    public var subtitle = ""
    public var darkBackground = true
    public var showCaptions = true
    public var largeLongEdge = 2048
    public var thumbnailLongEdge = 480
    public var watermarkText = ""

    public init() {}
}

public struct WebGalleryItem: Equatable, Sendable {
    public var largeFile: String
    public var thumbnailFile: String
    public var title: String
    public var caption: String

    public init(largeFile: String, thumbnailFile: String, title: String = "", caption: String = "") {
        self.largeFile = largeFile
        self.thumbnailFile = thumbnailFile
        self.title = title
        self.caption = caption
    }
}

public enum WebGallery {
    /// Escapes text for HTML content and attribute values.
    public static func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&#39;"
            default: result.append(character)
            }
        }
        return result
    }

    /// A relative link to a file in the gallery folder, safe in an attribute.
    static func link(_ file: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#"))
        let encoded = file.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        return escape(encoded.joined(separator: "/"))
    }

    public static func indexHTML(settings: WebGallerySettings, items: [WebGalleryItem]) -> String {
        let background = settings.darkBackground ? "#1b1b1b" : "#f4f3f1"
        let text = settings.darkBackground ? "#dcdcdc" : "#2a2a2a"
        let muted = settings.darkBackground ? "#9a9a9a" : "#6a6a6a"
        var html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(settings.title))</title>
        <style>
        body { margin: 0; background: \(background); color: \(text); font: 15px/1.5 -apple-system, "Helvetica Neue", Arial, sans-serif; }
        header { padding: 48px 24px 24px; text-align: center; }
        h1 { font-weight: 300; font-size: 32px; letter-spacing: 0.04em; margin: 0; }
        header p { color: \(muted); margin: 8px 0 0; }
        main { display: grid; grid-template-columns: repeat(auto-fill, minmax(240px, 1fr)); gap: 12px; padding: 0 24px 48px; max-width: 1400px; margin: 0 auto; }
        figure { margin: 0; }
        figure a { display: block; aspect-ratio: 3 / 2; background: rgba(127,127,127,0.12); }
        figure img { width: 100%; height: 100%; object-fit: contain; display: block; }
        figcaption { color: \(muted); font-size: 13px; padding: 6px 2px 0; }
        footer { text-align: center; color: \(muted); font-size: 12px; padding: 24px; }
        </style>
        </head>
        <body>
        <header>
        <h1>\(escape(settings.title))</h1>

        """
        if !settings.subtitle.isEmpty { html += "<p>\(escape(settings.subtitle))</p>\n" }
        html += "</header>\n<main>\n"
        for item in items {
            let label = item.title.isEmpty ? item.caption : item.title
            html += "<figure><a href=\"\(link(item.largeFile))\"><img src=\"\(link(item.thumbnailFile))\" alt=\"\(escape(label))\" loading=\"lazy\"></a>"
            if settings.showCaptions && !(item.title.isEmpty && item.caption.isEmpty) {
                let parts = [item.title, item.caption].filter { !$0.isEmpty }.map(escape)
                html += "<figcaption>\(parts.joined(separator: " — "))</figcaption>"
            }
            html += "</figure>\n"
        }
        html += "</main>\n<footer>\(items.count) photograph\(items.count == 1 ? "" : "s")</footer>\n</body>\n</html>\n"
        return html
    }
}

