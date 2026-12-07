import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A paper or page size in points (1/72 inch).
public struct PaperSize: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var name: String
    public var width: Double
    public var height: Double
    public var id: String { name }

    public init(name: String, width: Double, height: Double) {
        self.name = name
        self.width = width
        self.height = height
    }

    public static func inches(_ name: String, _ w: Double, _ h: Double) -> PaperSize { PaperSize(name: name, width: w * 72, height: h * 72) }
    public static func millimetres(_ name: String, _ w: Double, _ h: Double) -> PaperSize {
        PaperSize(name: name, width: w / 25.4 * 72, height: h / 25.4 * 72)
    }

    public static let printSizes: [PaperSize] = [
        .inches("Letter (8.5 × 11 in)", 8.5, 11), .millimetres("A4 (210 × 297 mm)", 210, 297),
        .millimetres("A3 (297 × 420 mm)", 297, 420), .inches("4 × 6 in", 4, 6), .inches("5 × 7 in", 5, 7),
        .inches("8 × 10 in", 8, 10), .inches("11 × 14 in", 11, 14), .inches("13 × 19 in", 13, 19),
    ]

    public static let bookSizes: [PaperSize] = [
        .inches("Square 8 × 8 in", 8, 8), .inches("Square 12 × 12 in", 12, 12), .inches("Landscape 10 × 8 in", 10, 8),
        .inches("Landscape 13 × 11 in", 13, 11), .inches("Portrait 8.5 × 11 in", 8.5, 11), .millimetres("A4 Landscape", 297, 210),
    ]

    public func oriented(landscape: Bool) -> PaperSize {
        let isLandscape = width > height
        guard isLandscape != landscape else { return self }
        return PaperSize(name: name, width: height, height: width)
    }
}

/// A rectangle in points, origin at the top-left of the page.
public struct Box: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var aspect: Double { height > 0 ? width / height : 1 }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    #if canImport(CoreGraphics)
    /// In a coordinate space whose origin is bottom-left (PDF, Core Graphics).
    public func cgRect(pageHeight: Double) -> CGRect {
        CGRect(x: x, y: pageHeight - y - height, width: width, height: height)
    }
    #endif
}

public enum FitMode: String, Codable, CaseIterable, Sendable {
    /// The whole photograph inside the cell, with space around it.
    case fit
    /// The cell filled, cropping the photograph's edges.
    case fill
}

public enum Placement {
    /// Where to draw a photograph of `aspect` (width ÷ height) in a cell, and
    /// which part of the photograph to show (normalised, origin top-left).
    public static func place(aspect: Double, in cell: Box, mode: FitMode) -> (frame: Box, crop: Box) {
        let full = Box(x: 0, y: 0, width: 1, height: 1)
        guard aspect > 0, cell.width > 0, cell.height > 0 else { return (cell, full) }
        if mode == .fit {
            if aspect > cell.aspect {
                let height = cell.width / aspect
                return (Box(x: cell.x, y: cell.y + (cell.height - height) / 2, width: cell.width, height: height), full)
            }
            let width = cell.height * aspect
            return (Box(x: cell.x + (cell.width - width) / 2, y: cell.y, width: width, height: cell.height), full)
        }
        if aspect > cell.aspect {
            let visible = cell.aspect / aspect
            return (cell, Box(x: (1 - visible) / 2, y: 0, width: visible, height: 1))
        }
        let visible = aspect / cell.aspect
        return (cell, Box(x: 0, y: (1 - visible) / 2, width: 1, height: visible))
    }
}

/// A grid of photographs per page, for prints and contact sheets.
public struct PrintLayout: Codable, Equatable, Sendable {
    public var paper = PaperSize.printSizes[0]
    public var landscape = false
    /// Margins in points.
    public var margin = 36.0
    public var rows = 1
    public var columns = 1
    /// Gap between cells in points.
    public var spacing = 12.0
    public var fit = FitMode.fit
    /// Room under each photograph for its file name or title.
    public var showCaptions = false
    /// Repeat each photograph to fill its page (e.g. several wallet prints of one photo).
    public var repeatOnePerPage = false

    public init() {}

    public var page: PaperSize { paper.oriented(landscape: landscape) }
    public var cellsPerPage: Int { max(rows, 1) * max(columns, 1) }

    public static let captionHeight = 14.0

    /// The photograph area of every cell on a page, row by row.
    public func cells() -> [Box] {
        let page = self.page
        let r = max(rows, 1), c = max(columns, 1)
        let usableWidth = max(page.width - 2 * margin - Double(c - 1) * spacing, 1)
        let usableHeight = max(page.height - 2 * margin - Double(r - 1) * spacing, 1)
        let cellWidth = usableWidth / Double(c), cellHeight = usableHeight / Double(r)
        let caption = showCaptions ? Self.captionHeight : 0
        var result: [Box] = []
        for row in 0..<r {
            for column in 0..<c {
                result.append(Box(x: margin + Double(column) * (cellWidth + spacing),
                                  y: margin + Double(row) * (cellHeight + spacing),
                                  width: cellWidth, height: max(cellHeight - caption, 1)))
            }
        }
        return result
    }

    /// Which photographs (by index) go on each page.
    public func pages(photoCount: Int) -> [[Int]] {
        guard photoCount > 0 else { return [] }
        if repeatOnePerPage { return (0..<photoCount).map { Array(repeating: $0, count: cellsPerPage) } }
        return stride(from: 0, to: photoCount, by: cellsPerPage).map { start in Array(start..<min(start + cellsPerPage, photoCount)) }
    }
}

/// Page designs for a book.
public enum BookTemplate: String, Codable, CaseIterable, Sendable {
    case single, fullBleed, twoAcross, twoStacked, fourGrid, oneWithCaption

    public var displayName: String {
        switch self {
        case .single: return "One Photo"
        case .fullBleed: return "Full Page"
        case .twoAcross: return "Two Side by Side"
        case .twoStacked: return "Two Stacked"
        case .fourGrid: return "Four in a Grid"
        case .oneWithCaption: return "One with Caption"
        }
    }

    public var photoCount: Int {
        switch self {
        case .single, .fullBleed, .oneWithCaption: return 1
        case .twoAcross, .twoStacked: return 2
        case .fourGrid: return 4
        }
    }

    /// Photo areas on a page, and the caption area if any.
    public func slots(page: PaperSize, margin: Double, gap: Double) -> (photos: [Box], caption: Box?) {
        let inner = Box(x: margin, y: margin, width: max(page.width - 2 * margin, 1), height: max(page.height - 2 * margin, 1))
        switch self {
        case .fullBleed:
            return ([Box(x: 0, y: 0, width: page.width, height: page.height)], nil)
        case .single:
            return ([inner], nil)
        case .oneWithCaption:
            let captionHeight = min(72, inner.height * 0.18)
            return ([Box(x: inner.x, y: inner.y, width: inner.width, height: inner.height - captionHeight - gap)],
                    Box(x: inner.x, y: inner.y + inner.height - captionHeight, width: inner.width, height: captionHeight))
        case .twoAcross:
            let w = (inner.width - gap) / 2
            return ([Box(x: inner.x, y: inner.y, width: w, height: inner.height),
                     Box(x: inner.x + w + gap, y: inner.y, width: w, height: inner.height)], nil)
        case .twoStacked:
            let h = (inner.height - gap) / 2
            return ([Box(x: inner.x, y: inner.y, width: inner.width, height: h),
                     Box(x: inner.x, y: inner.y + h + gap, width: inner.width, height: h)], nil)
        case .fourGrid:
            let w = (inner.width - gap) / 2, h = (inner.height - gap) / 2
            return ([Box(x: inner.x, y: inner.y, width: w, height: h), Box(x: inner.x + w + gap, y: inner.y, width: w, height: h),
                     Box(x: inner.x, y: inner.y + h + gap, width: w, height: h),
                     Box(x: inner.x + w + gap, y: inner.y + h + gap, width: w, height: h)], nil)
        }
    }
}

public struct BookPage: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var template: BookTemplate
    /// Indexes into the book's photographs, one per slot.
    public var photos: [Int]

    public init(template: BookTemplate, photos: [Int]) {
        self.template = template
        self.photos = photos
    }
}

public struct BookSettings: Codable, Equatable, Sendable {
    public var size = PaperSize.bookSizes[0]
    public var margin = 36.0
    public var gap = 12.0
    public var fit = FitMode.fill
    public var title = ""

    public init() {}

    /// Lays photographs out page by page, cycling through the given templates.
    public static func autoLayout(photoCount: Int, templates: [BookTemplate]) -> [BookPage] {
        let cycle = templates.isEmpty ? [BookTemplate.single] : templates
        var pages: [BookPage] = [], next = 0, index = 0
        while next < photoCount {
            let template = cycle[index % cycle.count]
            let count = min(template.photoCount, photoCount - next)
            // A last page with fewer photographs than slots uses a one-photo page instead of empty slots.
            let chosen = count < template.photoCount ? (count == 1 ? BookTemplate.single : .twoAcross) : template
            pages.append(BookPage(template: chosen, photos: Array(next..<(next + min(count, chosen.photoCount)))))
            next += min(count, chosen.photoCount)
            index += 1
        }
        return pages
    }
}

/// Slideshow timing and order.
public struct SlideshowSettings: Codable, Equatable, Sendable {
    public var slideSeconds = 4.0
    public var fadeSeconds = 1.0
    public var shuffle = false
    public var loop = true
    public var showCaptions = true

    public init() {}

    /// Playing order. Shuffling is repeatable for a given seed.
    public func order(count: Int, seed: UInt64) -> [Int] {
        var indexes = Array(0..<max(count, 0))
        guard shuffle, count > 1 else { return indexes }
        var state = seed | 1
        for i in stride(from: indexes.count - 1, to: 0, by: -1) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let j = Int((state >> 33) % UInt64(i + 1))
            indexes.swapAt(i, j)
        }
        return indexes
    }

    /// Which slide is showing at a time, and how far the fade into the next one has got (0...1).
    public func position(at seconds: Double, count: Int) -> (slide: Int, next: Int, fade: Double)? {
        guard count > 0, slideSeconds > 0 else { return nil }
        let total = slideSeconds * Double(count)
        guard loop || seconds < total else { return nil }
        let t = loop ? seconds.truncatingRemainder(dividingBy: total) : seconds
        let slide = min(Int(t / slideSeconds), count - 1)
        let into = t - Double(slide) * slideSeconds
        let fadeStart = slideSeconds - min(fadeSeconds, slideSeconds)
        let fade = into > fadeStart && fadeSeconds > 0 ? min((into - fadeStart) / fadeSeconds, 1) : 0
        let next = slide + 1 < count ? slide + 1 : (loop ? 0 : slide)
        return (slide, next, next == slide ? 0 : fade)
    }
}
