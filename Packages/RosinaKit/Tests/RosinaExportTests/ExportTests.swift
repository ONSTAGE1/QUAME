import XCTest
@testable import RosinaExport

final class NamingTemplateTests: XCTestCase {
    private var context: NamingContext {
        var components = DateComponents()
        components.year = 2026; components.month = 3; components.day = 9
        components.hour = 14; components.minute = 5; components.second = 7
        let date = Calendar.current.date(from: components)!
        return NamingContext(originalName: "IMG_0412", sequence: 7, captureDate: date, rating: 4, camera: "Canon EOS R6m2")
    }

    func testTokens() {
        XCTAssertEqual(NamingTemplate.render("{name}", context: context), "IMG_0412")
        XCTAssertEqual(NamingTemplate.render("", context: context), "IMG_0412")
        XCTAssertEqual(NamingTemplate.render("Wedding-{seq}", context: context), "Wedding-0007")
        XCTAssertEqual(NamingTemplate.render("{date}_{time}_{name}", context: context), "20260309_140507_IMG_0412")
        XCTAssertEqual(NamingTemplate.render("{camera} {rating}star", context: context), "Canon EOS R6m2 4star")
    }

    func testUnsafeCharactersAreRemoved() {
        XCTAssertEqual(NamingTemplate.render("a/b:c", context: context), "a-b-c")
        XCTAssertEqual(NamingTemplate.render("..{name}", context: context), "IMG_0412")
        XCTAssertEqual(NamingTemplate.render("///", context: context), "---")
        var noDate = context
        noDate.captureDate = nil
        XCTAssertEqual(NamingTemplate.render("{date}", context: noDate), "IMG_0412")   // empty result falls back
    }
}

final class ExportPlannerTests: XCTestCase {
    func testNeverReturnsAnExistingReservedOrOriginalPath() {
        let existing: Set<String> = ["/out/IMG_1.jpg", "/out/IMG_1-1.jpg"]
        let first = ExportPlanner.destination(folder: "/out", baseName: "IMG_1", fileExtension: "jpg",
                                              reserved: [], protectedPaths: [], exists: { existing.contains($0) })
        XCTAssertEqual(first, "/out/IMG_1-2.jpg")

        // Two photographs with the same name in one batch get distinct files.
        let a = ExportPlanner.destination(folder: "/out", baseName: "A", fileExtension: "jpg",
                                          reserved: [], protectedPaths: [], exists: { _ in false })
        let b = ExportPlanner.destination(folder: "/out", baseName: "A", fileExtension: "jpg",
                                          reserved: [a], protectedPaths: [], exists: { _ in false })
        XCTAssertEqual(a, "/out/A.jpg")
        XCTAssertEqual(b, "/out/A-1.jpg")

        // Exporting a JPEG into the folder of its own original must not target the original,
        // even if the file system reports it missing or differs only by letter case.
        let safe = ExportPlanner.destination(folder: "/shoot", baseName: "IMG_9", fileExtension: "jpg",
                                             reserved: [], protectedPaths: ["/shoot/IMG_9.JPG"], exists: { _ in false })
        XCTAssertEqual(safe, "/shoot/IMG_9-1.jpg")
    }

    func testSettingsAndPresetsCoding() throws {
        var settings = ExportSettings()
        settings.format = .tiff
        settings.longEdge = 3000
        settings.colorSpace = .proPhotoRGB
        settings.watermarkText = "© Studio"
        XCTAssertEqual(try JSONDecoder().decode(ExportSettings.self, from: JSONEncoder().encode(settings)), settings)
        XCTAssertEqual(try JSONDecoder().decode(ExportSettings.self, from: Data("{}".utf8)), ExportSettings())
        XCTAssertEqual(ExportSettings().upscaleFactor, 1)
        XCTAssertEqual(ExportPreset.builtIn.count, 3)
        XCTAssertEqual(ExportFormat.jpeg.fileExtension, "jpg")
    }
}
