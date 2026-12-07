import XCTest
import RosinaCatalogue
import RosinaExport
@testable import RosinaPlugins

final class PluginRegistryTests: XCTestCase {
    func testBuiltInPlugins() {
        XCTAssertEqual(PluginRegistry.builtIn.map(\.id), ["claude", "edit-in", "pixieset"])
        XCTAssertEqual(Set(PluginRegistry.builtIn.map(\.id)).count, PluginRegistry.builtIn.count)
        XCTAssertEqual(PluginRegistry.descriptor("claude")?.usesNetwork, true)
        XCTAssertEqual(PluginRegistry.descriptor("pixieset")?.usesNetwork, false)
        XCTAssertNil(PluginRegistry.descriptor("unknown"))
    }
}

final class ExternalEditorTests: XCTestCase {
    func testSettingsForTheCopy() throws {
        let editor = ExternalEditor(name: "Reblum", appPath: "/Applications/Reblum.app")
        let settings = editor.exportSettings(outputFolder: "/Users/me/Pictures/Rosina Edits")
        XCTAssertEqual(settings.format, .tiff)
        XCTAssertTrue(settings.sixteenBit)
        XCTAssertEqual(settings.colorSpace, .adobeRGB)
        XCTAssertNil(settings.longEdge)
        XCTAssertEqual(settings.watermarkText, "")
        XCTAssertEqual(NamingTemplate.render(settings.namingTemplate, context: NamingContext(originalName: "IMG_0412", sequence: 1)),
                       "IMG_0412-Edit")
        var jpeg = editor
        jpeg.format = .jpeg
        XCTAssertFalse(jpeg.exportSettings(outputFolder: "/x").sixteenBit)    // JPEG has no 16-bit
        XCTAssertEqual(try JSONDecoder().decode(ExternalEditor.self, from: JSONEncoder().encode(editor)), editor)
        XCTAssertEqual(ExternalEditor.displayName(forAppAt: "/Applications/Some Retoucher.app"), "Some Retoucher")
        XCTAssertEqual(ExternalEditor.displayName(forAppAt: ""), "External Editor")
    }
}

final class DeliveryTests: XCTestCase {
    func testPixiesetAddressesAreChecked() {
        XCTAssertTrue(DeliveryCollection.isValidPixiesetURL("https://galleries.pixieset.com/collections/12345"))
        XCTAssertTrue(DeliveryCollection.isValidPixiesetURL("https://pixieset.com/"))
        XCTAssertTrue(DeliveryCollection.isValidPixiesetURL("  https://studio.pixieset.com/x  "))
        XCTAssertFalse(DeliveryCollection.isValidPixiesetURL("http://galleries.pixieset.com/"))        // not https
        XCTAssertFalse(DeliveryCollection.isValidPixiesetURL("https://pixieset.com.evil.example/"))
        XCTAssertFalse(DeliveryCollection.isValidPixiesetURL("https://notpixieset.com/"))
        XCTAssertFalse(DeliveryCollection.isValidPixiesetURL("file:///etc/passwd"))
        XCTAssertFalse(DeliveryCollection.isValidPixiesetURL(""))
    }

    func testUploadFolderAndSettings() {
        let date = Date(timeIntervalSince1970: 1_765_100_000)      // 2025-12-07 09:33:20 UTC
        let utc = TimeZone(identifier: "UTC")!
        var collection = DeliveryCollection(name: "Smith Wedding", setName: "Ceremony")
        XCTAssertEqual(collection.batchFolder(root: "/Deliveries", date: date, timeZone: utc),
                       "/Deliveries/Smith Wedding/Ceremony/Upload 2025-12-07 09.33.20")
        collection.setName = "  "
        collection.name = "../../Library/Hack: Test"
        XCTAssertEqual(collection.batchFolder(root: "/Deliveries", date: date, timeZone: utc),
                       "/Deliveries/-..-Library-Hack- Test/Upload 2025-12-07 09.33.20")    // stays inside the root

        collection.quality = 0.2
        collection.longEdge = 3000
        collection.watermarkText = "© Studio"
        let settings = collection.exportSettings(outputFolder: "/out")
        XCTAssertEqual(settings.format, .jpeg)
        XCTAssertEqual(settings.colorSpace, .sRGB)
        XCTAssertEqual(settings.quality, 0.5)                 // never below 0.5
        XCTAssertEqual(settings.longEdge, 3000)
        XCTAssertEqual(settings.watermarkText, "© Studio")
        XCTAssertEqual(try JSONDecoder().decode(DeliveryCollection.self, from: JSONEncoder().encode(collection)), collection)
    }

    func testStatusAndCatalogueStorage() throws {
        let catalogue = try Catalogue()
        var ids: [Int64] = []
        for name in ["a", "b", "c", "d"] {
            ids.append(try XCTUnwrap(catalogue.add(NewPhoto(originalPath: "/s/\(name).CR3", fileType: "cr3", isRaw: true))).id)
        }
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        try catalogue.addToDelivery(collectionID: "C1", photoIDs: [ids[0], ids[1], ids[2]], at: t0)
        try catalogue.addToDelivery(collectionID: "C1", photoIDs: [ids[0]], at: t0.addingTimeInterval(99))   // no duplicate
        try catalogue.addToDelivery(collectionID: "C2", photoIDs: [ids[3]], at: t0)
        try catalogue.markDelivered(collectionID: "C1", photoID: ids[0], exportedPath: "/u/a.jpg", at: t0.addingTimeInterval(10))
        try catalogue.markDelivered(collectionID: "C1", photoID: ids[1], exportedPath: "/u/b.jpg", at: t0.addingTimeInterval(10))
        // b is edited after its delivery; a was edited before.
        try catalogue.saveEdit(photoID: ids[0], settings: Data("x".utf8), history: nil, updatedAt: t0.addingTimeInterval(5))
        try catalogue.saveEdit(photoID: ids[1], settings: Data("y".utf8), history: nil, updatedAt: t0.addingTimeInterval(20))

        let members = try catalogue.deliveryMembers(collectionID: "C1")
        XCTAssertEqual(members.map(\.photoID), [ids[0], ids[1], ids[2]])
        XCTAssertEqual(members[0].exportedPath, "/u/a.jpg")
        let status = DeliveryStatus.classify(members, editedAt: try catalogue.editUpdatedDates())
        XCTAssertEqual(status.new, [ids[2]])
        XCTAssertEqual(status.modified, [ids[1]])
        XCTAssertEqual(status.delivered, [ids[0]])
        XCTAssertEqual(status.pending, [ids[2], ids[1]])

        try catalogue.removeFromDelivery(collectionID: "C1", photoIDs: [ids[2]])
        XCTAssertEqual(try catalogue.deliveryMembers(collectionID: "C1").count, 2)
        try catalogue.removeFromCatalogue(ids: [ids[0]])
        XCTAssertEqual(try catalogue.deliveryMembers(collectionID: "C1").map(\.photoID), [ids[1]])
        try catalogue.removeDeliveryCollection("C1")
        XCTAssertTrue(try catalogue.deliveryMembers(collectionID: "C1").isEmpty)
        XCTAssertEqual(try catalogue.deliveryMembers(collectionID: "C2").count, 1)
        XCTAssertEqual(try catalogue.photoCount(), 3)       // delivery never removes photographs

        try catalogue.updateFileInfo(photoID: ids[1], fileSize: 42, modifiedAt: t0, pixelWidth: 100, pixelHeight: nil)
        let updated = try XCTUnwrap(catalogue.photo(id: ids[1]))
        XCTAssertEqual(updated.fileSize, 42)
        XCTAssertEqual(updated.pixelWidth, 100)
        XCTAssertEqual(updated.fileModifiedAt, t0)
    }
}
