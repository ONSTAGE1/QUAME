import XCTest
@testable import RosinaAIModels

final class TilingTests: XCTestCase {
    func testKeptRegionsCoverTheImageExactlyOnceAndTilesStayInBounds() {
        for (width, height, size, overlap) in [(6000, 4000, 1024, 64), (1000, 700, 512, 32), (300, 200, 512, 32),
                                               (1025, 1024, 1024, 100), (5, 5, 4, 1), (7919, 3, 256, 16)] {
            let tiles = TilePlanner.tiles(width: width, height: height, tileSize: size, overlap: overlap)
            var coverage = [UInt8](repeating: 0, count: width * height)
            for tile in tiles {
                XCTAssertTrue(tile.x >= 0 && tile.y >= 0 && tile.x + tile.width <= width && tile.y + tile.height <= height)
                XCTAssertTrue(tile.width <= size && tile.height <= size)
                // The kept region lies inside the processed region.
                XCTAssertTrue(tile.keepX >= tile.x && tile.keepX + tile.keepWidth <= tile.x + tile.width)
                XCTAssertTrue(tile.keepY >= tile.y && tile.keepY + tile.keepHeight <= tile.y + tile.height)
                for y in tile.keepY..<(tile.keepY + tile.keepHeight) {
                    for x in tile.keepX..<(tile.keepX + tile.keepWidth) { coverage[y * width + x] += 1 }
                }
            }
            XCTAssertTrue(coverage.allSatisfy { $0 == 1 }, "\(width)x\(height) tile \(size) overlap \(overlap)")
        }
        XCTAssertEqual(TilePlanner.tiles(width: 300, height: 200, tileSize: 512, overlap: 32).count, 1)
        XCTAssertTrue(TilePlanner.tiles(width: 0, height: 10, tileSize: 512, overlap: 0).isEmpty)
    }

    func testInteriorTilesSeeContextBeyondWhatTheyKeep() {
        let tiles = TilePlanner.tiles(width: 4000, height: 1000, tileSize: 1024, overlap: 64)
        let interior = tiles[1]
        XCTAssertEqual(interior.keepX - interior.x, 64)
        XCTAssertGreaterThanOrEqual((interior.x + interior.width) - (interior.keepX + interior.keepWidth), 64)
    }

    func testProcessorReportsProgressStopsOnCancelAndNamesTheFailedTile() throws {
        let tiles = TilePlanner.tiles(width: 2000, height: 1000, tileSize: 512, overlap: 16)
        var fractions: [Double] = []
        let results = try TiledProcessor.run(tiles, progress: { fractions.append($0) }) { $0.keepWidth * $0.keepHeight }
        XCTAssertEqual(results.reduce(0, +), 2000 * 1000)
        XCTAssertEqual(fractions.count, tiles.count)
        XCTAssertEqual(fractions.last, 1)
        XCTAssertEqual(fractions, fractions.sorted())

        var processed = 0
        XCTAssertThrowsError(try TiledProcessor.run(tiles, isCancelled: { processed >= 3 }) { _ in processed += 1 }) {
            XCTAssertEqual($0 as? TiledProcessingError, .cancelled)
        }
        XCTAssertEqual(processed, 3)

        struct Boom: Error {}
        var index = 0
        XCTAssertThrowsError(try TiledProcessor.run(tiles) { _ -> Int in
            defer { index += 1 }
            if index == 2 { throw Boom() }
            return 0
        }) {
            guard case TiledProcessingError.tileFailed(let failed, _) = $0 else { return XCTFail("wrong error") }
            XCTAssertEqual(failed, 2)
        }
    }
}

final class ModelRecordTests: XCTestCase {
    func testNamesVersionsAndNewestWins() throws {
        let parsed = ModelRecord.parse(URL(fileURLWithPath: "/m/SkinSegmentation-v1.2.mlmodelc"))
        XCTAssertEqual(parsed?.name, "SkinSegmentation")
        XCTAssertEqual(parsed?.version, "1.2")
        XCTAssertEqual(ModelRecord.parse(URL(fileURLWithPath: "/m/Denoise.mlpackage"))?.version, "1")
        XCTAssertEqual(ModelRecord.parse(URL(fileURLWithPath: "/m/hair-video.mlmodelc"))?.name, "hair-video")
        XCTAssertNil(ModelRecord.parse(URL(fileURLWithPath: "/m/readme.txt")))
        XCTAssertTrue(ModelRecord.isVersion("1.10", newerThan: "1.9"))
        XCTAssertTrue(ModelRecord.isVersion("2", newerThan: "1.9.9"))
        XCTAssertFalse(ModelRecord.isVersion("1.0", newerThan: "1"))

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rosina-models-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["Skin-v1.9.mlmodelc", "Skin-v1.10.mlmodelc", "Hair-v2.mlpackage", "notes.txt"] {
            try FileManager.default.createDirectory(at: directory.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let found = ModelRecord.scan(directory)
        XCTAssertEqual(found.map(\.name), ["Hair", "Skin"])
        XCTAssertEqual(found.map(\.version), ["2", "1.10"])
        XCTAssertTrue(ModelRecord.scan(directory.appendingPathComponent("missing")).isEmpty)
    }
}
