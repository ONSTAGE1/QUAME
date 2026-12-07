#if canImport(CoreImage) && canImport(CoreText) && canImport(ImageIO)
import Foundation
import CoreGraphics
import CoreImage
import CoreText
import RosinaCatalogue
import RosinaDevelop
import RosinaExport
import RosinaRender

/// A photograph with the edit to render it with.
public struct OutputPhoto: Sendable {
    public var photo: PhotoRecord
    public var settings: EditSettings
    public init(photo: PhotoRecord, settings: EditSettings) {
        self.photo = photo
        self.settings = settings
    }
}

public enum OutputError: Error, CustomStringConvertible {
    case cannotCreate(String)
    case cancelled
    public var description: String {
        switch self {
        case .cannotCreate(let path): return "Could not create \(path)."
        case .cancelled: return "Cancelled."
        }
    }
}

/// Writes print layouts and books as PDF files, rendering each photograph
/// with its edits at print resolution. Originals are only read.
public final class PDFWriter: @unchecked Sendable {
    private let engine: RenderEngine
    public var pixelsPerInch = 300.0

    public init(engine: RenderEngine) { self.engine = engine }

    private func render(_ item: OutputPhoto, for box: Box) -> CGImage? {
        let needed = Int(max(box.width, box.height) / 72 * pixelsPerInch)
        let maxDimension = min(max(needed * 2, 800), 8000)
        guard let source = try? engine.loadSource(url: item.photo.originalURL, isRaw: item.photo.isRaw,
                                                  maxDimension: maxDimension) else { return nil }
        return engine.renderCGImage(source: source, settings: item.settings)
    }

    private func draw(_ image: CGImage, in cell: Box, mode: FitMode, context: CGContext, pageHeight: Double) {
        let aspect = Double(image.width) / Double(max(image.height, 1))
        let placed = Placement.place(aspect: aspect, in: cell, mode: mode)
        let crop = CGRect(x: placed.crop.x * Double(image.width), y: placed.crop.y * Double(image.height),
                          width: placed.crop.width * Double(image.width), height: placed.crop.height * Double(image.height)).integral
        let visible = (placed.crop.width < 1 || placed.crop.height < 1) ? (image.cropping(to: crop) ?? image) : image
        context.interpolationQuality = .high
        context.draw(visible, in: placed.frame.cgRect(pageHeight: pageHeight))
    }

    private func drawText(_ text: String, in box: Box, size: Double, context: CGContext, pageHeight: Double, centred: Bool) {
        guard !text.isEmpty else { return }
        let font = CTFontCreateWithName("Helvetica Neue" as CFString, size, nil)
        let color = CGColor(gray: 0.15, alpha: 1)
        var alignment: CTTextAlignment = centred ? .center : .left
        let style = withUnsafeBytes(of: &alignment) { bytes in
            [CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: bytes.baseAddress!)]
        }
        let paragraph = CTParagraphStyleCreate(style, style.count)
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: box.cgRect(pageHeight: pageHeight), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil), context)
    }

    private func makeContext(_ url: URL, page: PaperSize, title: String) throws -> CGContext {
        var mediaBox = CGRect(x: 0, y: 0, width: page.width, height: page.height)
        let info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "Rosina"]
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, info as CFDictionary) else {
            throw OutputError.cannotCreate(url.path)
        }
        return context
    }

    /// Writes a print layout. `progress` is called with (pages done, total).
    public func writePrint(layout: PrintLayout, photos: [OutputPhoto], to url: URL,
                           progress: (Int, Int) -> Void = { _, _ in }, isCancelled: () -> Bool = { false }) throws {
        let page = layout.page
        let context = try makeContext(url, page: page, title: "Rosina Print")
        let cells = layout.cells()
        let pages = layout.pages(photoCount: photos.count)
        var cache: [Int: CGImage] = [:]
        for (number, indexes) in pages.enumerated() {
            if isCancelled() { context.closePDF(); throw OutputError.cancelled }
            context.beginPDFPage(nil)
            for (slot, index) in indexes.enumerated() where slot < cells.count {
                let item = photos[index]
                if cache[index] == nil { cache[index] = render(item, for: cells[slot]) }
                if let image = cache[index] {
                    draw(image, in: cells[slot], mode: layout.fit, context: context, pageHeight: page.height)
                }
                if layout.showCaptions {
                    let cell = cells[slot]
                    drawText(item.photo.title ?? item.photo.displayName,
                             in: Box(x: cell.x, y: cell.y + cell.height + 2, width: cell.width, height: PrintLayout.captionHeight),
                             size: 9, context: context, pageHeight: page.height, centred: true)
                }
            }
            context.endPDFPage()
            if layout.repeatOnePerPage { cache.removeAll() }
            progress(number + 1, pages.count)
        }
        context.closePDF()
    }

    /// Writes a book: a title page (when the book has a title) and one PDF page per book page.
    public func writeBook(settings: BookSettings, pages: [BookPage], photos: [OutputPhoto], to url: URL,
                          progress: (Int, Int) -> Void = { _, _ in }, isCancelled: () -> Bool = { false }) throws {
        let size = settings.size
        let context = try makeContext(url, page: size, title: settings.title.isEmpty ? "Rosina Book" : settings.title)
        if !settings.title.isEmpty {
            context.beginPDFPage(nil)
            drawText(settings.title, in: Box(x: settings.margin, y: size.height * 0.42, width: size.width - 2 * settings.margin, height: 60),
                     size: 28, context: context, pageHeight: size.height, centred: true)
            context.endPDFPage()
        }
        for (number, page) in pages.enumerated() {
            if isCancelled() { context.closePDF(); throw OutputError.cancelled }
            context.beginPDFPage(nil)
            let slots = page.template.slots(page: size, margin: settings.margin, gap: settings.gap)
            for (slot, index) in page.photos.enumerated() where slot < slots.photos.count && index < photos.count {
                if let image = render(photos[index], for: slots.photos[slot]) {
                    let mode: FitMode = page.template == .fullBleed ? .fill : settings.fit
                    draw(image, in: slots.photos[slot], mode: mode, context: context, pageHeight: size.height)
                }
            }
            if let caption = slots.caption, let index = page.photos.first, index < photos.count {
                let photo = photos[index].photo
                let text = [photo.title, photo.caption].compactMap { $0 }.joined(separator: "\n")
                drawText(text, in: caption, size: 11, context: context, pageHeight: size.height, centred: true)
            }
            context.endPDFPage()
            progress(number + 1, pages.count)
        }
        context.closePDF()
    }
}

/// Writes a web gallery folder: large/, thumbs/ and index.html.
public final class WebGalleryWriter: @unchecked Sendable {
    private let engine: RenderEngine
    public init(engine: RenderEngine) { self.engine = engine }

    /// Creates a new folder inside `parent` and fills it. Never writes into an
    /// existing folder. Returns the new folder.
    public func write(settings: WebGallerySettings, photos: [OutputPhoto], inside parent: URL,
                      protectedPaths: Set<String>, progress: (Int, Int) -> Void = { _, _ in }) throws -> URL {
        let fileManager = FileManager.default
        let base = NamingTemplate.render(settings.title.isEmpty ? "Gallery" : settings.title,
                                         context: NamingContext(originalName: "Gallery", sequence: 1))
        var folder = parent.appendingPathComponent(base, isDirectory: true)
        var attempt = 1
        while fileManager.fileExists(atPath: folder.path) {
            folder = parent.appendingPathComponent("\(base)-\(attempt)", isDirectory: true)
            attempt += 1
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let items = photos.map { ExportItem(photo: $0.photo, settings: $0.settings) }
        let exporter = Exporter(engine: engine)
        func settingsFor(_ subfolder: String, edge: Int, watermark: String) -> ExportSettings {
            var export = ExportSettings()
            export.format = .jpeg
            export.quality = subfolder == "thumbs" ? 0.8 : 0.88
            export.colorSpace = .sRGB
            export.longEdge = edge
            export.namingTemplate = "{seq}"
            export.outputFolder = folder.appendingPathComponent(subfolder).path
            export.watermarkText = watermark
            return export
        }
        let large = exporter.export(items: items, settings: settingsFor("large", edge: settings.largeLongEdge, watermark: settings.watermarkText),
                                    protectedPaths: protectedPaths, progress: { progress($0.completed, items.count * 2) })
        let thumbs = exporter.export(items: items, settings: settingsFor("thumbs", edge: settings.thumbnailLongEdge, watermark: ""),
                                     protectedPaths: protectedPaths, progress: { progress(items.count + $0.completed, items.count * 2) })
        let largeByPhoto = Dictionary(large.exported.map { ($0.photoID, $0.path) }, uniquingKeysWith: { a, _ in a })
        let thumbByPhoto = Dictionary(thumbs.exported.map { ($0.photoID, $0.path) }, uniquingKeysWith: { a, _ in a })
        let galleryItems: [WebGalleryItem] = photos.compactMap { item in
            guard let largePath = largeByPhoto[item.photo.id], let thumbPath = thumbByPhoto[item.photo.id] else { return nil }
            return WebGalleryItem(largeFile: "large/" + URL(fileURLWithPath: largePath).lastPathComponent,
                                  thumbnailFile: "thumbs/" + URL(fileURLWithPath: thumbPath).lastPathComponent,
                                  title: item.photo.title ?? "", caption: item.photo.caption ?? "")
        }
        let html = WebGallery.indexHTML(settings: settings, items: galleryItems)
        try html.write(to: folder.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        return folder
    }
}
#endif
