import XCTest
@testable import RosinaCatalogue

final class MigrationTests: XCTestCase {
    /// A catalogue made by an earlier version, with data in every table, keeps
    /// all of it through the upgrade that rebuilds the photos table.
    func testUpgradeFromVersion5KeepsEverything() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rosina-migrate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Catalogue.sqlite")
        do {
            let old = try Database(path: url.path)
            try old.executeScript("PRAGMA foreign_keys = ON;")
            try Catalogue.migrate(old, upTo: 5)
            try old.execute("""
                INSERT INTO photos (id, original_path, file_name, folder_path, file_type, is_raw, rating, color_label, imported_at)
                VALUES (7, '/s/A.CR3', 'A.CR3', '/s', 'cr3', 1, 4, 2, 100), (9, '/s/B.JPG', 'B.JPG', '/s', 'jpeg', 0, 1, 0, 100)
                """)
            try old.execute("INSERT INTO edits (photo_id, settings, history, updated_at) VALUES (7, X'7B7D', NULL, 5)")
            try old.execute("INSERT INTO culling (photo_id, user_category) VALUES (9, 'reject')")
            try old.execute("INSERT INTO delivery_members (collection_id, photo_id, added_at) VALUES ('C', 7, 1)")
            XCTAssertEqual(try old.query("PRAGMA user_version").first?["user_version"].int64, 5)
        }

        let catalogue = try Catalogue(url: url)
        XCTAssertEqual(try catalogue.schemaVersion(), Catalogue.currentSchemaVersion)
        let a = try XCTUnwrap(catalogue.photo(id: 7))
        XCTAssertEqual(a.rating, 4)
        XCTAssertEqual(a.colorLabel, .yellow)
        XCTAssertEqual(a.flag, PhotoFlag.none)
        XCTAssertNil(a.masterID)
        XCTAssertEqual(try catalogue.edit(photoID: 7)?.settings, Data("{}".utf8))           // edits survived
        XCTAssertEqual(try catalogue.cullingUserCategories(), [9: "reject"])
        XCTAssertEqual(try catalogue.deliveryMembers(collectionID: "C").map(\.photoID), [7])
        // References still cascade after the rebuild.
        try catalogue.removeFromCatalogue(ids: [7])
        XCTAssertNil(try catalogue.edit(photoID: 7))
        XCTAssertTrue(try catalogue.deliveryMembers(collectionID: "C").isEmpty)
        // A new photograph gets an id after the old ones.
        let added = try XCTUnwrap(catalogue.add(NewPhoto(originalPath: "/s/C.JPG", fileType: "jpeg", isRaw: false)))
        XCTAssertGreaterThan(added.id, 9)
    }
}

final class OrganisingTests: XCTestCase {
    private func photo(_ catalogue: Catalogue, _ name: String) throws -> PhotoRecord {
        try XCTUnwrap(catalogue.add(NewPhoto(originalPath: "/shoot/\(name)", fileType: "cr3", isRaw: true, fileSize: 100)))
    }

    func testFlagsTitlesAndSearch() throws {
        let catalogue = try Catalogue()
        let a = try photo(catalogue, "A.CR3"), b = try photo(catalogue, "B.CR3"), c = try photo(catalogue, "C.CR3")
        try catalogue.setFlag(.picked, forPhotoIDs: [a.id])
        try catalogue.setFlag(.rejected, forPhotoIDs: [b.id])
        func ids(_ flag: FlagFilter) throws -> Set<Int64> {
            var filter = PhotoFilter(); filter.flag = flag
            return Set(try catalogue.photos(matching: filter).map(\.id))
        }
        XCTAssertEqual(try ids(.picked), [a.id])
        XCTAssertEqual(try ids(.rejected), [b.id])
        XCTAssertEqual(try ids(.unflagged), [c.id])
        XCTAssertEqual(try ids(.notRejected), [a.id, c.id])
        XCTAssertEqual(try catalogue.photoCount(), 3)                       // rejecting removes nothing

        try catalogue.setTitle("  First dance ", caption: "", forPhotoID: c.id)
        let titled = try XCTUnwrap(catalogue.photo(id: c.id))
        XCTAssertEqual(titled.title, "First dance")
        XCTAssertNil(titled.caption)
        var search = PhotoFilter(); search.searchText = "dance"
        XCTAssertEqual(try catalogue.photos(matching: search).map(\.id), [c.id])
    }

    func testKeywords() throws {
        let catalogue = try Catalogue()
        let a = try photo(catalogue, "A.CR3"), b = try photo(catalogue, "B.CR3")
        XCTAssertEqual(Catalogue.cleanKeywords(["bride, Groom; bride", " ", "rings\nflowers"]), ["bride", "Groom", "rings", "flowers"])
        try catalogue.addKeywords(["Bride", "rings"], toPhotoIDs: [a.id, b.id])
        try catalogue.addKeywords(["bride"], toPhotoIDs: [a.id])                // same keyword, any case
        XCTAssertEqual(try catalogue.keywords(forPhotoID: a.id), ["Bride", "rings"])
        XCTAssertEqual(try catalogue.keywordCounts().map(\.name), ["Bride", "rings"])
        XCTAssertEqual(try catalogue.keywordCounts().map(\.count), [2, 2])

        var filter = PhotoFilter(); filter.keyword = "BRIDE"
        XCTAssertEqual(Set(try catalogue.photos(matching: filter).map(\.id)), [a.id, b.id])
        var search = PhotoFilter(); search.searchText = "ring"
        XCTAssertEqual(try catalogue.photos(matching: search).count, 2)

        try catalogue.removeKeyword("rings", fromPhotoIDs: [a.id, b.id])
        XCTAssertEqual(try catalogue.keywordCounts().map(\.name), ["Bride"])    // unused keywords are tidied
        XCTAssertEqual(try catalogue.keywordsByPhoto()[a.id], ["Bride"])
    }

    func testVirtualCopies() throws {
        let catalogue = try Catalogue()
        let master = try photo(catalogue, "A.CR3")
        try catalogue.setRating(3, forPhotoIDs: [master.id])
        try catalogue.addKeywords(["portrait"], toPhotoIDs: [master.id])
        try catalogue.saveEdit(photoID: master.id, settings: Data("edit".utf8), history: Data("h".utf8))

        let copy1 = try XCTUnwrap(catalogue.createVirtualCopy(of: master.id))
        let copy2 = try XCTUnwrap(catalogue.createVirtualCopy(of: copy1.id))      // a copy of a copy belongs to the master
        XCTAssertEqual(copy1.masterID, master.id)
        XCTAssertEqual(copy2.masterID, master.id)
        XCTAssertEqual(copy1.copyName, "Copy 1")
        XCTAssertEqual(copy2.copyName, "Copy 2")
        XCTAssertEqual(copy1.displayName, "A.CR3 (Copy 1)")
        XCTAssertEqual(copy1.originalPath, master.originalPath)                    // same file, no file copied
        XCTAssertEqual(copy1.rating, 3)
        XCTAssertEqual(try catalogue.keywords(forPhotoID: copy1.id), ["portrait"])
        XCTAssertEqual(try catalogue.edit(photoID: copy1.id)?.settings, Data("edit".utf8))
        XCTAssertNil(try catalogue.edit(photoID: copy1.id)?.history)

        // Copies are independent.
        try catalogue.setRating(5, forPhotoIDs: [copy1.id])
        XCTAssertEqual(try catalogue.photo(id: master.id)?.rating, 3)
        // Re-importing the file does not see a duplicate through the copies.
        XCTAssertTrue(try catalogue.contains(originalPath: master.originalPath))
        XCTAssertNil(try catalogue.add(NewPhoto(originalPath: master.originalPath, fileType: "cr3", isRaw: true)))
        XCTAssertEqual(try catalogue.photoCount(), 3)
        // Removing the master removes its copies.
        try catalogue.removeFromCatalogue(ids: [master.id])
        XCTAssertEqual(try catalogue.photoCount(), 0)
    }

    func testCollectionsAndSnapshots() throws {
        let catalogue = try Catalogue()
        let a = try photo(catalogue, "A.CR3"), b = try photo(catalogue, "B.CR3")
        let id = try catalogue.createCollection(name: " Album ")
        try catalogue.addToCollection(id: id, photoIDs: [a.id, b.id, a.id])
        let smart = try catalogue.createCollection(name: "Five stars", smartRules: SmartCollection(rules: [SmartRule(field: .rating, value: "5")]).data)
        let listed = try catalogue.collections()
        XCTAssertEqual(listed.map(\.name), ["Album", "Five stars"])
        XCTAssertEqual(listed[0].photoCount, 2)
        XCTAssertFalse(listed[0].isSmart)
        XCTAssertTrue(listed[1].isSmart)
        XCTAssertEqual(SmartCollection.decode(try XCTUnwrap(listed[1].smartRules))?.rules.first?.value, "5")

        var filter = PhotoFilter(); filter.collectionID = id
        XCTAssertEqual(try catalogue.photos(matching: filter).count, 2)
        try catalogue.removeFromCollection(id: id, photoIDs: [b.id])
        XCTAssertEqual(try catalogue.photos(matching: filter).map(\.id), [a.id])
        var none = PhotoFilter(); none.photoIDs = []
        XCTAssertTrue(try catalogue.photos(matching: none).isEmpty)
        var explicit = PhotoFilter(); explicit.photoIDs = [b.id]
        XCTAssertEqual(try catalogue.photos(matching: explicit).map(\.id), [b.id])

        try catalogue.updateCollection(id: smart, name: "Best", smartRules: nil)
        XCTAssertEqual(try catalogue.collections().map(\.name), ["Album", "Best"])
        try catalogue.deleteCollection(id: id)
        XCTAssertEqual(try catalogue.collections().count, 1)
        XCTAssertEqual(try catalogue.photoCount(), 2)                             // photographs stay

        let snap = try catalogue.addSnapshot(photoID: a.id, name: "Before grading", settings: Data("s1".utf8))
        try catalogue.addSnapshot(photoID: a.id, name: "Warm", settings: Data("s2".utf8))
        XCTAssertEqual(try catalogue.snapshots(photoID: a.id).map(\.name), ["Before grading", "Warm"])
        try catalogue.deleteSnapshot(id: snap)
        XCTAssertEqual(try catalogue.snapshots(photoID: a.id).map(\.settings), [Data("s2".utf8)])
        try catalogue.removeFromCatalogue(ids: [a.id])
        XCTAssertTrue(try catalogue.snapshots(photoID: a.id).isEmpty)

        XCTAssertTrue(try catalogue.hasPhoto(fileName: "B.CR3", fileSize: 100))
        XCTAssertFalse(try catalogue.hasPhoto(fileName: "B.CR3", fileSize: 101))
    }
}

final class SmartCollectionTests: XCTestCase {
    private func record(rating: Int = 0, flag: PhotoFlag = .none, label: ColorLabel = .none, raw: Bool = true,
                        name: String = "IMG_1.CR3", camera: String? = "Canon EOS R6m2", lens: String? = "RF85mm F1.2",
                        captured: Date? = nil, title: String? = nil) -> PhotoRecord {
        PhotoRecord(id: 1, originalPath: "/wedding/\(name)", fileName: name, folderPath: "/wedding", fileType: "cr3",
                    isRaw: raw, fileSize: 1, fileModifiedAt: nil, pixelWidth: nil, pixelHeight: nil, captureDate: captured,
                    cameraMake: "Canon", cameraModel: camera, lensModel: lens, iso: nil, aperture: nil, shutterSpeed: nil,
                    focalLength: nil, rating: rating, colorLabel: label, importedAt: Date(), flag: flag, title: title)
    }

    func testRules() {
        let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
        let now = Date(timeIntervalSince1970: 1_765_000_000)       // 2025-12-06
        func matches(_ rule: SmartRule, _ photo: PhotoRecord, keywords: Set<String> = [], edited: Bool = false) -> Bool {
            SmartCollection(rules: [rule]).matches(photo, keywords: keywords, edited: edited, now: now, calendar: utc)
        }
        XCTAssertTrue(matches(SmartRule(field: .rating, value: "4"), record(rating: 5)))
        XCTAssertFalse(matches(SmartRule(field: .rating, value: "4"), record(rating: 3)))
        XCTAssertTrue(matches(SmartRule(field: .rating, op: .atMost, value: "1"), record(rating: 0)))
        XCTAssertFalse(matches(SmartRule(field: .rating, value: "many"), record(rating: 5)))
        XCTAssertTrue(matches(SmartRule(field: .flag, value: "Picked"), record(flag: .picked)))
        XCTAssertTrue(matches(SmartRule(field: .flag, op: .notEquals, value: "rejected"), record(flag: .none)))
        XCTAssertTrue(matches(SmartRule(field: .colorLabel, value: "red"), record(label: .red)))
        XCTAssertTrue(matches(SmartRule(field: .keyword, value: "brid"), record(), keywords: ["Bride"]))
        XCTAssertFalse(matches(SmartRule(field: .keyword, op: .equals, value: "brid"), record(), keywords: ["Bride"]))
        XCTAssertTrue(matches(SmartRule(field: .keyword, op: .doesNotContain, value: "groom"), record(), keywords: ["Bride"]))
        XCTAssertTrue(matches(SmartRule(field: .camera, value: "r6"), record()))
        XCTAssertTrue(matches(SmartRule(field: .lens, op: .doesNotContain, value: "50mm"), record()))
        XCTAssertTrue(matches(SmartRule(field: .title, value: "dance"), record(title: "First Dance")))
        XCTAssertTrue(matches(SmartRule(field: .isRaw, op: .isFalse), record(raw: false)))
        XCTAssertTrue(matches(SmartRule(field: .edited, op: .isTrue), record(), edited: true))
        XCTAssertTrue(matches(SmartRule(field: .captureDate, value: "7"), record(captured: now.addingTimeInterval(-3 * 86_400))))
        XCTAssertFalse(matches(SmartRule(field: .captureDate, value: "7"), record(captured: now.addingTimeInterval(-30 * 86_400))))
        XCTAssertFalse(matches(SmartRule(field: .captureDate, value: "7"), record(captured: nil)))
        XCTAssertTrue(matches(SmartRule(field: .captureDate, op: .before, value: "2025-12-01"), record(captured: now.addingTimeInterval(-10 * 86_400))))
        XCTAssertTrue(matches(SmartRule(field: .captureDate, op: .after, value: "2025-12-01"), record(captured: now)))
        XCTAssertFalse(matches(SmartRule(field: .captureDate, op: .after, value: "2025-12-06"), record(captured: now)))  // same day is not after

        let both = SmartCollection(matchAll: true, rules: [SmartRule(field: .rating, value: "3"), SmartRule(field: .flag, value: "picked")])
        XCTAssertFalse(both.matches(record(rating: 5)))
        XCTAssertTrue(both.matches(record(rating: 5, flag: .picked)))
        var either = both
        either.matchAll = false
        XCTAssertTrue(either.matches(record(rating: 5)))
        XCTAssertTrue(SmartCollection().matches(record()))                       // no rules: everything
        XCTAssertEqual(SmartCollection.decode(both.data), both)
        XCTAssertNil(SmartCollection.decode(Data("nope".utf8)))
        for field in SmartRule.Field.allCases { XCTAssertFalse(field.operators.isEmpty) }
    }
}

final class LocationTests: XCTestCase {
    func testLocationsStoreClearAndValidate() throws {
        let catalogue = try Catalogue()
        var new = NewPhoto(originalPath: "/a/1.JPG", fileType: "jpeg", isRaw: false)
        new.latitude = 51.5
        new.longitude = -0.12
        let a = try XCTUnwrap(catalogue.add(new))
        XCTAssertEqual(a.latitude, 51.5)
        XCTAssertTrue(a.hasLocation)
        let copy = try XCTUnwrap(catalogue.createVirtualCopy(of: a.id))
        XCTAssertEqual(copy.longitude, -0.12)
        try catalogue.setLocation(latitude: nil, longitude: nil, forPhotoIDs: [a.id])
        XCTAssertFalse(try XCTUnwrap(catalogue.photo(id: a.id)).hasLocation)
        try catalogue.setLocation(latitude: -33.9, longitude: 151.2, forPhotoIDs: [a.id])
        XCTAssertEqual(try catalogue.photo(id: a.id)?.latitude, -33.9)
        XCTAssertThrowsError(try catalogue.setLocation(latitude: 91, longitude: 0, forPhotoIDs: [a.id]))
        XCTAssertThrowsError(try catalogue.setLocation(latitude: 10, longitude: nil, forPhotoIDs: [a.id]))
        XCTAssertEqual(try catalogue.schemaVersion(), 7)
    }
}
