import XCTest
@testable import RosinaCatalogue

final class CatalogueTests: XCTestCase {
    private func sample(_ path: String, raw: Bool = false, camera: String? = nil,
                        lens: String? = nil, capture: TimeInterval? = nil) -> NewPhoto {
        NewPhoto(originalPath: path, fileType: raw ? "cr3" : "jpeg", isRaw: raw, fileSize: 1234,
                 captureDate: capture.map(Date.init(timeIntervalSince1970:)),
                 cameraMake: camera == nil ? nil : "Canon", cameraModel: camera, lensModel: lens,
                 iso: 400, aperture: 2.8, shutterSpeed: 1.0 / 250, focalLength: 85)
    }

    func testAddStoresReferenceAndMetadata() throws {
        let catalogue = try Catalogue()
        let record = try XCTUnwrap(catalogue.add(sample("/shoots/a/IMG_0001.CR3", raw: true,
                                                        camera: "Canon EOS R6m2", capture: 1_700_000_000)))
        XCTAssertEqual(record.originalPath, "/shoots/a/IMG_0001.CR3")
        XCTAssertEqual(record.fileName, "IMG_0001.CR3")
        XCTAssertEqual(record.folderPath, "/shoots/a")
        XCTAssertTrue(record.isRaw)
        XCTAssertEqual(record.cameraModel, "Canon EOS R6m2")
        XCTAssertEqual(record.iso, 400)
        XCTAssertEqual(record.aperture, 2.8)
        XCTAssertEqual(record.captureDate, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(record.rating, 0)
        XCTAssertEqual(record.colorLabel, .none)
        XCTAssertEqual(try catalogue.photoCount(), 1)
    }

    func testAddingSamePathTwiceIsIgnored() throws {
        let catalogue = try Catalogue()
        XCTAssertNotNil(try catalogue.add(sample("/a/1.jpg")))
        XCTAssertNil(try catalogue.add(sample("/a/1.jpg")))
        XCTAssertEqual(try catalogue.photoCount(), 1)
        XCTAssertTrue(try catalogue.contains(originalPath: "/a/1.jpg"))
        XCTAssertFalse(try catalogue.contains(originalPath: "/a/2.jpg"))
    }

    func testRatingsAndLabels() throws {
        let catalogue = try Catalogue()
        let a = try XCTUnwrap(catalogue.add(sample("/a/1.jpg")))
        let b = try XCTUnwrap(catalogue.add(sample("/a/2.jpg")))
        try catalogue.setRating(4, forPhotoIDs: [a.id, b.id])
        try catalogue.setColorLabel(.green, forPhotoIDs: [b.id])
        XCTAssertEqual(try catalogue.photo(id: a.id)?.rating, 4)
        XCTAssertEqual(try catalogue.photo(id: b.id)?.rating, 4)
        XCTAssertEqual(try catalogue.photo(id: a.id)?.colorLabel, ColorLabel.none)
        XCTAssertEqual(try catalogue.photo(id: b.id)?.colorLabel, .green)
        // Out-of-range ratings are clamped.
        try catalogue.setRating(9, forPhotoIDs: [a.id])
        XCTAssertEqual(try catalogue.photo(id: a.id)?.rating, 5)
        try catalogue.setRating(-3, forPhotoIDs: [a.id])
        XCTAssertEqual(try catalogue.photo(id: a.id)?.rating, 0)
    }

    func testSearchAndFilters() throws {
        let catalogue = try Catalogue()
        let a = try XCTUnwrap(catalogue.add(sample("/wedding/IMG_0001.CR3", raw: true,
            camera: "Canon EOS R6m2", lens: "RF85mm F1.2 L USM", capture: 100)))
        let b = try XCTUnwrap(catalogue.add(sample("/wedding/IMG_0002.JPG",
            camera: "Canon EOS R5", lens: "RF24-70mm F2.8 L IS USM", capture: 200)))
        let c = try XCTUnwrap(catalogue.add(sample("/studio/100%_final.jpg", capture: 300)))
        try catalogue.setRating(5, forPhotoIDs: [a.id])
        try catalogue.setRating(3, forPhotoIDs: [b.id])
        try catalogue.setColorLabel(.red, forPhotoIDs: [b.id])

        func ids(_ configure: (inout PhotoFilter) -> Void) throws -> Set<Int64> {
            var filter = PhotoFilter()
            configure(&filter)
            return Set(try catalogue.photos(matching: filter).map(\.id))
        }

        XCTAssertEqual(try ids { _ in }, [a.id, b.id, c.id])
        XCTAssertEqual(try ids { $0.searchText = "img_000" }, [a.id, b.id])   // case-insensitive
        XCTAssertEqual(try ids { $0.searchText = "rf85" }, [a.id])            // lens
        XCTAssertEqual(try ids { $0.searchText = "R5" }, [b.id])              // camera
        XCTAssertEqual(try ids { $0.searchText = "wedding canon" }, [a.id, b.id]) // all terms
        XCTAssertEqual(try ids { $0.searchText = "wedding studio" }, [])
        XCTAssertEqual(try ids { $0.searchText = "100%" }, [c.id])            // % is literal
        XCTAssertEqual(try ids { $0.searchText = "IMG_" }, [a.id, b.id])      // _ is literal
        XCTAssertEqual(try ids { $0.minimumRating = 3 }, [a.id, b.id])
        XCTAssertEqual(try ids { $0.minimumRating = 4 }, [a.id])
        XCTAssertEqual(try ids { $0.colorLabel = .red }, [b.id])
        XCTAssertEqual(try ids { $0.fileKind = .raw }, [a.id])
        XCTAssertEqual(try ids { $0.fileKind = .nonRaw }, [b.id, c.id])
        XCTAssertEqual(try ids { $0.cameraModel = "Canon EOS R5" }, [b.id])
        XCTAssertEqual(try ids { $0.folderPath = "/studio" }, [c.id])
        XCTAssertEqual(try ids { $0.folderPath = "/wedding"; $0.minimumRating = 4 }, [a.id])
    }

    func testSorting() throws {
        let catalogue = try Catalogue()
        let a = try XCTUnwrap(catalogue.add(sample("/x/b.jpg", capture: 100)))
        let b = try XCTUnwrap(catalogue.add(sample("/x/a.jpg", capture: 300)))
        let c = try XCTUnwrap(catalogue.add(sample("/x/C.jpg", capture: 200)))
        try catalogue.setRating(5, forPhotoIDs: [c.id])
        XCTAssertEqual(try catalogue.photos(sortedBy: .captureDateNewest).map(\.id), [b.id, c.id, a.id])
        XCTAssertEqual(try catalogue.photos(sortedBy: .captureDateOldest).map(\.id), [a.id, c.id, b.id])
        XCTAssertEqual(try catalogue.photos(sortedBy: .fileName).map(\.id), [b.id, a.id, c.id])
        XCTAssertEqual(try catalogue.photos(sortedBy: .ratingHighest).first?.id, c.id)
    }

    func testFoldersAndCameras() throws {
        let catalogue = try Catalogue()
        try catalogue.add(sample("/a/1.jpg", camera: "Canon EOS R6m2"))
        try catalogue.add(sample("/a/2.jpg", camera: "Canon EOS R6m2"))
        try catalogue.add(sample("/b/3.jpg", camera: "Canon EOS R5"))
        try catalogue.add(sample("/b/4.jpg"))
        XCTAssertEqual(try catalogue.folders(), [FolderSummary(path: "/a", photoCount: 2),
                                                 FolderSummary(path: "/b", photoCount: 2)])
        XCTAssertEqual(try catalogue.cameraModels(), ["Canon EOS R5", "Canon EOS R6m2"])
    }

    func testRemoveFromCatalogue() throws {
        let catalogue = try Catalogue()
        let a = try XCTUnwrap(catalogue.add(sample("/a/1.jpg")))
        try catalogue.add(sample("/a/2.jpg"))
        try catalogue.removeFromCatalogue(ids: [a.id])
        XCTAssertEqual(try catalogue.photos().map(\.fileName), ["2.jpg"])
    }

    func testCataloguePersistsAcrossReopen() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rosina-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("nested/Catalogue.sqlite")

        var id: Int64 = 0
        do {
            let catalogue = try Catalogue(url: url)
            id = try XCTUnwrap(catalogue.add(sample("/a/1.CR3", raw: true, camera: "Canon EOS R6m2"))).id
            try catalogue.setRating(5, forPhotoIDs: [id])
            try catalogue.setColorLabel(.purple, forPhotoIDs: [id])
        }
        let reopened = try Catalogue(url: url)
        let record = try XCTUnwrap(reopened.photo(id: id))
        XCTAssertEqual(record.originalPath, "/a/1.CR3")
        XCTAssertEqual(record.rating, 5)
        XCTAssertEqual(record.colorLabel, .purple)
        XCTAssertEqual(try reopened.schemaVersion(), Catalogue.currentSchemaVersion)
    }
}

final class CatalogueEditTests: XCTestCase {
    func testEditsAreStoredReplacedAndRemoved() throws {
        let catalogue = try Catalogue()
        let photo = try XCTUnwrap(catalogue.add(NewPhoto(originalPath: "/a/1.CR3", fileType: "cr3", isRaw: true)))
        XCTAssertNil(try catalogue.edit(photoID: photo.id))

        try catalogue.saveEdit(photoID: photo.id, settings: Data("one".utf8), history: nil)
        try catalogue.saveEdit(photoID: photo.id, settings: Data("two".utf8), history: Data("h".utf8))
        let stored = try XCTUnwrap(catalogue.edit(photoID: photo.id))
        XCTAssertEqual(stored.settings, Data("two".utf8))
        XCTAssertEqual(stored.history, Data("h".utf8))
        XCTAssertEqual(try catalogue.editedPhotoIDs(), [photo.id])

        try catalogue.removeEdit(photoID: photo.id)
        XCTAssertNil(try catalogue.edit(photoID: photo.id))
    }

    func testRemovingAPhotographRemovesItsEdit() throws {
        let catalogue = try Catalogue()
        let photo = try XCTUnwrap(catalogue.add(NewPhoto(originalPath: "/a/1.jpg", fileType: "jpeg", isRaw: false)))
        try catalogue.saveEdit(photoID: photo.id, settings: Data("x".utf8), history: nil)
        try catalogue.removeFromCatalogue(ids: [photo.id])
        XCTAssertTrue(try catalogue.editedPhotoIDs().isEmpty)
    }

    func testEditsPersistAcrossReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rosina-edit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Catalogue.sqlite")
        var id: Int64 = 0
        do {
            let catalogue = try Catalogue(url: url)
            id = try XCTUnwrap(catalogue.add(NewPhoto(originalPath: "/a/1.jpg", fileType: "jpeg", isRaw: false))).id
            try catalogue.saveEdit(photoID: id, settings: Data("saved".utf8), history: nil)
        }
        let reopened = try Catalogue(url: url)
        XCTAssertEqual(try reopened.edit(photoID: id)?.settings, Data("saved".utf8))
        XCTAssertEqual(try reopened.schemaVersion(), Catalogue.currentSchemaVersion)
    }
}

final class CatalogueCullingTests: XCTestCase {
    func testAnalysesAndUserCategoriesAreIndependentAndCascade() throws {
        let catalogue = try Catalogue()
        let a = try XCTUnwrap(catalogue.add(NewPhoto(originalPath: "/a/1.CR3", fileType: "cr3", isRaw: true)))
        let b = try XCTUnwrap(catalogue.add(NewPhoto(originalPath: "/a/2.CR3", fileType: "cr3", isRaw: true)))

        // A decision can be recorded before a photograph is analysed, and survives analysis.
        try catalogue.setCullingUserCategory("reject", forPhotoIDs: [b.id])
        try catalogue.saveCullingAnalysis(photoID: a.id, analysis: Data("A1".utf8))
        try catalogue.saveCullingAnalysis(photoID: a.id, analysis: Data("A2".utf8))
        try catalogue.saveCullingAnalysis(photoID: b.id, analysis: Data("B".utf8))
        XCTAssertEqual(try catalogue.cullingAnalyses(), [a.id: Data("A2".utf8), b.id: Data("B".utf8)])
        XCTAssertEqual(try catalogue.cullingUserCategories(), [b.id: "reject"])

        try catalogue.setCullingUserCategory("select", forPhotoIDs: [a.id, b.id])
        try catalogue.setCullingUserCategory(nil, forPhotoIDs: [b.id])
        XCTAssertEqual(try catalogue.cullingUserCategories(), [a.id: "select"])
        XCTAssertEqual(try catalogue.cullingAnalyses().count, 2)     // clearing a decision keeps the analysis

        try catalogue.removeFromCatalogue(ids: [a.id])
        XCTAssertEqual(try catalogue.cullingAnalyses().keys.sorted(), [b.id])
        XCTAssertTrue(try catalogue.cullingUserCategories().isEmpty)
        XCTAssertEqual(try catalogue.photoCount(), 1)                // rejecting never removes a photograph
    }
}
