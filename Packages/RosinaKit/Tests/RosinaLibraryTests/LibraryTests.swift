import XCTest
import RosinaCatalogue
@testable import RosinaLibrary

// Header bytes of the formats under test. These are format signatures only,
// not complete photographs; decoding real CR3 files is verified on macOS.
enum Fixture {
    static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x10] + Array("Exif".utf8) + [0, 0])
    static let cr3 = Data([0x00, 0x00, 0x00, 0x18] + Array("ftypcrx ".utf8)
                          + [0, 0, 0, 1] + Array("crx isom".utf8))
    static let heic = Data([0x00, 0x00, 0x00, 0x18] + Array("ftypheic".utf8) + [0, 0, 0, 0])
    static let mp4 = Data([0x00, 0x00, 0x00, 0x18] + Array("ftypisom".utf8) + [0, 0, 0, 0])
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D])
    static let tiffLE = Data([0x49, 0x49, 0x2A, 0x00, 0x08, 0, 0, 0, 0, 0, 0, 0])
    static let tiffBE = Data([0x4D, 0x4D, 0x00, 0x2A, 0, 0, 0, 0x08, 0, 0, 0, 0])
    static let cr2 = Data([0x49, 0x49, 0x2A, 0x00, 0x10, 0, 0, 0] + Array("CR".utf8) + [2, 0])
    static let psd = Data(Array("8BPS".utf8) + [0, 1, 0, 0, 0, 0, 0, 0])
    static let raf = Data(Array("FUJIFILMCCD-RAW 0201".utf8))
    static let text = Data("These are my notes about the shoot.".utf8)
}

final class ImageFileTypeTests: XCTestCase {
    func testDetectsCanonCR3ByContent() {
        XCTAssertEqual(ImageFileType.detect(header: Fixture.cr3, fileExtension: "CR3"), .cr3)
        // Content wins even when the extension is wrong or missing.
        XCTAssertEqual(ImageFileType.detect(header: Fixture.cr3, fileExtension: "dat"), .cr3)
        XCTAssertEqual(ImageFileType.cr3.isRaw, true)
    }

    func testDetectsJPEGByContent() {
        XCTAssertEqual(ImageFileType.detect(header: Fixture.jpeg, fileExtension: "jpg"), .jpeg)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.jpeg, fileExtension: ""), .jpeg)
        XCTAssertEqual(ImageFileType.jpeg.isRaw, false)
    }

    func testRejectsFilesThatOnlyLookLikePhotographsByName() {
        XCTAssertNil(ImageFileType.detect(header: Fixture.text, fileExtension: "cr3"))
        XCTAssertNil(ImageFileType.detect(header: Fixture.text, fileExtension: "jpg"))
        XCTAssertNil(ImageFileType.detect(header: Fixture.mp4, fileExtension: "cr3"))
        XCTAssertNil(ImageFileType.detect(header: Data(), fileExtension: "jpg"))
        XCTAssertNil(ImageFileType.detect(header: Data([0xFF, 0xD8]), fileExtension: "jpg"))
    }

    func testOtherFormats() {
        XCTAssertEqual(ImageFileType.detect(header: Fixture.png, fileExtension: "png"), .png)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.heic, fileExtension: "heic"), .heif)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.psd, fileExtension: "psd"), .psd)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.raf, fileExtension: "raf"), .raf)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.cr2, fileExtension: "cr2"), .cr2)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.tiffLE, fileExtension: "tif"), .tiff)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.tiffBE, fileExtension: "tiff"), .tiff)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.tiffLE, fileExtension: "DNG"), .dng)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.tiffLE, fileExtension: "nef"), .nef)
        XCTAssertEqual(ImageFileType.detect(header: Fixture.tiffLE, fileExtension: "ARW"), .arw)
    }

    func testExtensions() {
        XCTAssertEqual(ImageFileType.fromExtension("CR3"), .cr3)
        XCTAssertEqual(ImageFileType.fromExtension("JPeG"), .jpeg)
        XCTAssertNil(ImageFileType.fromExtension("xmp"))
    }
}

private struct StubMetadataReader: MetadataReading {
    func readMetadata(at url: URL) -> PhotoMetadata? {
        PhotoMetadata(pixelWidth: 6000, pixelHeight: 4000, cameraMake: "Canon",
                      cameraModel: "Canon EOS R6m2", iso: 800)
    }
}

final class ImportServiceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rosina-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("session/day2"),
                                                withIntermediateDirectories: true)
        try Fixture.cr3.write(to: root.appendingPathComponent("session/IMG_0001.CR3"))
        try Fixture.jpeg.write(to: root.appendingPathComponent("session/IMG_0001.JPG"))
        try Fixture.cr3.write(to: root.appendingPathComponent("session/day2/IMG_0002.CR3"))
        try Fixture.text.write(to: root.appendingPathComponent("session/notes.txt"))
        try Fixture.text.write(to: root.appendingPathComponent("session/broken.jpg"))
        try Fixture.jpeg.write(to: root.appendingPathComponent("session/.hidden.jpg"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func snapshot() throws -> [String: Data] {
        var result: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        for case let url as URL in enumerator {
            var isDirectory: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            if !isDirectory.boolValue { result[url.path] = try Data(contentsOf: url) }
        }
        return result
    }

    func testImportsFolderRecursivelyAndLeavesOriginalsUntouched() throws {
        let before = try snapshot()
        let catalogue = try Catalogue()
        let service = ImportService(catalogue: catalogue, metadataReader: StubMetadataReader())
        var progressCalls = 0
        let summary = service.importItems(at: [root.appendingPathComponent("session")],
                                          progress: { _ in progressCalls += 1 })

        XCTAssertEqual(summary.imported.map(\.fileName).sorted(),
                       ["IMG_0001.CR3", "IMG_0001.JPG", "IMG_0002.CR3"])
        XCTAssertEqual(summary.unsupported, 2)          // notes.txt and broken.jpg
        XCTAssertEqual(summary.alreadyInCatalogue, 0)
        XCTAssertTrue(summary.failures.isEmpty)
        XCTAssertEqual(progressCalls, 5)                // hidden file is skipped entirely

        let raws = try catalogue.photos(matching: { var f = PhotoFilter(); f.fileKind = .raw; return f }())
        XCTAssertEqual(raws.count, 2)
        XCTAssertTrue(raws.allSatisfy { $0.fileType == "cr3" && $0.cameraModel == "Canon EOS R6m2" })
        XCTAssertEqual(raws.first?.pixelWidth, 6000)
        XCTAssertEqual(raws.first?.fileSize, Int64(Fixture.cr3.count))
        XCTAssertEqual(try catalogue.folders().count, 2)

        XCTAssertEqual(try snapshot(), before, "import must not modify, add or remove any file")
    }

    func testReimportDoesNotDuplicate() throws {
        let catalogue = try Catalogue()
        let service = ImportService(catalogue: catalogue, metadataReader: nil)
        _ = service.importItems(at: [root])
        let second = service.importItems(at: [root])
        XCTAssertTrue(second.imported.isEmpty)
        XCTAssertEqual(second.alreadyInCatalogue, 3)
        XCTAssertEqual(try catalogue.photoCount(), 3)
    }

    func testImportsIndividualFilesAndHonoursCancellation() throws {
        let catalogue = try Catalogue()
        let service = ImportService(catalogue: catalogue, metadataReader: nil)
        let single = service.importItems(at: [root.appendingPathComponent("session/IMG_0001.JPG")])
        XCTAssertEqual(single.imported.count, 1)
        XCTAssertEqual(single.imported.first?.fileType, "jpeg")

        let cancelled = service.importItems(at: [root], isCancelled: { true })
        XCTAssertTrue(cancelled.wasCancelled)
        XCTAssertTrue(cancelled.imported.isEmpty)
        XCTAssertEqual(try catalogue.photoCount(), 1)
    }
}
