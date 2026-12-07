import XCTest
@testable import RosinaOutput
import RosinaCatalogue

final class PlacementTests: XCTestCase {
    func testFitAndFill() {
        let cell = Box(x: 10, y: 20, width: 300, height: 200)
        // A tall photo fitted: full height, centred horizontally.
        let fit = Placement.place(aspect: 0.5, in: cell, mode: .fit)
        XCTAssertEqual(fit.frame, Box(x: 110, y: 20, width: 100, height: 200))
        XCTAssertEqual(fit.crop, Box(x: 0, y: 0, width: 1, height: 1))
        // A wide photo fitted: full width.
        XCTAssertEqual(Placement.place(aspect: 3, in: cell, mode: .fit).frame, Box(x: 10, y: 20 + 50, width: 300, height: 100))
        // Filled: the cell, with the photo's sides cropped evenly.
        let fill = Placement.place(aspect: 3, in: cell, mode: .fill)
        XCTAssertEqual(fill.frame, cell)
        XCTAssertEqual(fill.crop.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(fill.crop.x, 0.25, accuracy: 1e-9)
        let tallFill = Placement.place(aspect: 0.75, in: cell, mode: .fill)
        XCTAssertEqual(tallFill.crop.height, 0.5, accuracy: 1e-9)
        XCTAssertEqual(tallFill.crop.y, 0.25, accuracy: 1e-9)
    }
}

final class PrintLayoutTests: XCTestCase {
    func testGridCellsStayInsideMarginsAndPaginate() {
        var layout = PrintLayout()
        layout.paper = .inches("Letter", 8.5, 11)
        layout.rows = 3
        layout.columns = 2
        layout.margin = 36
        layout.spacing = 12
        let cells = layout.cells()
        XCTAssertEqual(cells.count, 6)
        for cell in cells {
            XCTAssertGreaterThanOrEqual(cell.x, 36 - 1e-9)
            XCTAssertGreaterThanOrEqual(cell.y, 36 - 1e-9)
            XCTAssertLessThanOrEqual(cell.x + cell.width, 612 - 36 + 1e-9)
            XCTAssertLessThanOrEqual(cell.y + cell.height, 792 - 36 + 1e-9)
        }
        XCTAssertEqual(cells[1].x - (cells[0].x + cells[0].width), 12, accuracy: 1e-9)
        XCTAssertEqual(layout.pages(photoCount: 13).map(\.count), [6, 6, 1])
        XCTAssertEqual(layout.pages(photoCount: 0), [])

        layout.repeatOnePerPage = true
        XCTAssertEqual(layout.pages(photoCount: 2), [[0, 0, 0, 0, 0, 0], [1, 1, 1, 1, 1, 1]])

        layout.landscape = true
        XCTAssertEqual(layout.page.width, 792)
        layout.showCaptions = true
        layout.rows = 1
        layout.columns = 1
        let single = layout.cells()[0]
        XCTAssertEqual(single.height, 612 - 72 - PrintLayout.captionHeight, accuracy: 1e-9)
        XCTAssertEqual(PaperSize.millimetres("A4", 210, 297).width, 595.2756, accuracy: 0.001)
    }

    func testBookTemplatesAndAutoLayout() {
        let page = PaperSize.inches("Square", 8, 8)
        for template in BookTemplate.allCases {
            let slots = template.slots(page: page, margin: 36, gap: 12)
            XCTAssertEqual(slots.photos.count, template.photoCount, template.rawValue)
            for box in slots.photos + [slots.caption].compactMap({ $0 }) {
                XCTAssertGreaterThanOrEqual(box.x, -1e-9)
                XCTAssertLessThanOrEqual(box.x + box.width, 576 + 1e-9)
                XCTAssertLessThanOrEqual(box.y + box.height, 576 + 1e-9)
            }
        }
        XCTAssertEqual(BookTemplate.fullBleed.slots(page: page, margin: 36, gap: 12).photos[0], Box(x: 0, y: 0, width: 576, height: 576))
        XCTAssertNotNil(BookTemplate.oneWithCaption.slots(page: page, margin: 36, gap: 12).caption)

        let pages = BookSettings.autoLayout(photoCount: 8, templates: [.fullBleed, .twoAcross, .fourGrid])
        XCTAssertEqual(pages.map(\.template), [.fullBleed, .twoAcross, .fourGrid, .fullBleed])   // the cycle starts again
        XCTAssertEqual(pages.flatMap(\.photos), Array(0..<8))                  // every photo once, in order
        let leftover = BookSettings.autoLayout(photoCount: 3, templates: [.fourGrid])
        XCTAssertEqual(leftover.map(\.template), [.twoAcross, .single])       // no empty slots
        XCTAssertEqual(leftover.flatMap(\.photos), [0, 1, 2])
        XCTAssertTrue(BookSettings.autoLayout(photoCount: 0, templates: []).isEmpty)
    }
}

final class SlideshowTests: XCTestCase {
    func testOrderAndTiming() {
        var settings = SlideshowSettings()
        XCTAssertEqual(settings.order(count: 4, seed: 9), [0, 1, 2, 3])
        settings.shuffle = true
        let shuffled = settings.order(count: 20, seed: 9)
        XCTAssertEqual(Set(shuffled), Set(0..<20))
        XCTAssertNotEqual(shuffled, Array(0..<20))
        XCTAssertEqual(settings.order(count: 20, seed: 9), shuffled)            // repeatable

        settings = SlideshowSettings()
        settings.slideSeconds = 4
        settings.fadeSeconds = 1
        XCTAssertEqual(settings.position(at: 1, count: 3)?.slide, 0)
        XCTAssertEqual(settings.position(at: 1, count: 3)?.fade, 0)
        XCTAssertEqual(settings.position(at: 3.5, count: 3)?.fade ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(settings.position(at: 3.5, count: 3)?.next, 1)
        XCTAssertEqual(settings.position(at: 13, count: 3)?.slide, 0)           // looped
        XCTAssertEqual(settings.position(at: 11.5, count: 3)?.next, 0)
        settings.loop = false
        XCTAssertNil(settings.position(at: 13, count: 3))
        XCTAssertEqual(settings.position(at: 11.5, count: 3)?.fade, 0)          // no fade after the last slide
        XCTAssertNil(settings.position(at: 0, count: 0))
    }
}

final class WebGalleryTests: XCTestCase {
    func testHTMLIsEscapedAndComplete() {
        var settings = WebGallerySettings()
        settings.title = "Smith & Jones <Wedding>"
        settings.subtitle = "June \"2026\""
        let html = WebGallery.indexHTML(settings: settings, items: [
            WebGalleryItem(largeFile: "large/IMG 1.jpg", thumbnailFile: "thumbs/IMG 1.jpg", title: "First <dance>", caption: "O'Brien"),
            WebGalleryItem(largeFile: "large/IMG_2.jpg", thumbnailFile: "thumbs/IMG_2.jpg"),
        ])
        XCTAssertTrue(html.contains("<title>Smith &amp; Jones &lt;Wedding&gt;</title>"))
        XCTAssertTrue(html.contains("June &quot;2026&quot;"))
        XCTAssertTrue(html.contains("href=\"large/IMG%201.jpg\""))
        XCTAssertTrue(html.contains("First &lt;dance&gt; — O&#39;Brien"))
        XCTAssertFalse(html.contains("<dance>"))
        XCTAssertFalse(html.contains("<script"))
        XCTAssertEqual(html.components(separatedBy: "<figure>").count - 1, 2)
        XCTAssertTrue(html.contains("2 photographs"))
        XCTAssertEqual(WebGallery.escape("a&b"), "a&amp;b")
        XCTAssertEqual(WebGallery.link("x/\"y\".jpg"), "x/%22y%22.jpg")
    }

    func testGPS() {
        let north = GPS.coordinate(latitude: 51.5, latitudeRef: "N", longitude: 0.12, longitudeRef: "W")
        XCTAssertEqual(north?.latitude, 51.5)
        XCTAssertEqual(north?.longitude, -0.12)
        XCTAssertEqual(GPS.coordinate(latitude: 33.9, latitudeRef: "S", longitude: 151.2, longitudeRef: "E")?.latitude, -33.9)
        XCTAssertNil(GPS.coordinate(latitude: 0, latitudeRef: "N", longitude: 0, longitudeRef: "E"))
        XCTAssertNil(GPS.coordinate(latitude: 95, latitudeRef: "N", longitude: 10, longitudeRef: "E"))
        XCTAssertNil(GPS.coordinate(latitude: nil, latitudeRef: nil, longitude: 1, longitudeRef: nil))
    }
}
