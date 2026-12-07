import XCTest
import RosinaCatalogue
import RosinaClaude
import RosinaCulling
import RosinaDevelop
import RosinaPresets
@testable import RosinaAssistant

final class AssistantHostTests: XCTestCase {
    private var directory: URL!
    private var catalogue: Catalogue!
    private var host: AssistantHost!
    private var ids: [Int64] = []

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("rosina-assistant-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        catalogue = try Catalogue()
        host = AssistantHost(catalogue: catalogue, presetsURL: directory.appendingPathComponent("Presets.json"))
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        // Two burst frames (one sharp, one blinking), one soft single, one unanalysed.
        let specs: [(String, TimeInterval, ImageAnalysis?)] = [
            ("IMG_1.CR3", 0, analysis(sharpness: 0.9)),
            ("IMG_2.CR3", 0.3, analysis(sharpness: 0.85, eyes: 0.05)),
            ("IMG_3.CR3", 600, analysis(sharpness: 0.05)),
            ("IMG_4.JPG", 900, nil),
        ]
        for (name, offset, analysis) in specs {
            let photo = try XCTUnwrap(catalogue.add(NewPhoto(
                originalPath: "/shoot/\(name)", fileType: name.hasSuffix("CR3") ? "cr3" : "jpeg", isRaw: name.hasSuffix("CR3"),
                captureDate: base.addingTimeInterval(offset), cameraModel: "Canon EOS R6m2", lensModel: "RF85mm F1.2 L USM",
                iso: 400, aperture: 2, shutterSpeed: 1.0 / 500, focalLength: 85)))
            ids.append(photo.id)
            if let analysis {
                try catalogue.saveCullingAnalysis(photoID: photo.id, analysis: JSONEncoder().encode(analysis))
            }
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func analysis(sharpness: Double, eyes: Double? = nil) -> ImageAnalysis {
        var faces: [FaceMetrics] = []
        if let eyes {
            faces = [FaceMetrics(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.25), eyesOpen: eyes,
                                 captureQuality: 0.8, yaw: 0, roll: 0, sharpness: sharpness, meanLuminance: 0.5)]
        }
        return ImageAnalysis(sharpness: sharpness, motionBlur: 0, meanLuminance: 0.45, clippedHighlights: 0,
                             clippedShadows: 0, hash: 0, faces: faces)
    }

    private func call(_ tool: String, _ json: String = "{}") throws -> JSONValue {
        try host.perform(tool: tool, input: XCTUnwrap(JSONValue.parse(Data(json.utf8))))
    }

    func testReadTools() throws {
        let info = try call("get_session_info")
        XCTAssertEqual(info["photographs"]?.intValue, 4)
        XCTAssertEqual(info["analysed_for_culling"]?.intValue, 3)
        XCTAssertEqual(info["cameras"]?.arrayValue, [.string("Canon EOS R6m2")])
        XCTAssertEqual(info["culling_categories"]?["reject"]?.intValue, 1)

        let listed = try call("list_photos", #"{"sort":"score","limit":2}"#)
        XCTAssertEqual(listed["total_matching"]?.intValue, 4)
        let rows = try XCTUnwrap(listed["photos"]?.arrayValue)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["file_name"]?.stringValue, "IMG_1.CR3")
        XCTAssertEqual(rows[0]["shutter"]?.stringValue, "1/500 s")
        XCTAssertEqual(rows[0]["group"]?["is_best"], .bool(true))
        XCTAssertEqual(try call("list_photos", #"{"category":"reject"}"#)["total_matching"]?.intValue, 1)
        XCTAssertEqual(try call("list_photos", #"{"has_faces":true}"#)["total_matching"]?.intValue, 1)

        let blinks = try call("find_photos_with_issue", #"{"issue":"closed_eyes"}"#)
        XCTAssertEqual(blinks["photos"]?.arrayValue?.map { $0["id"]?.intValue }, [Int(ids[1])])
        XCTAssertEqual(blinks["not_yet_analysed"]?.intValue, 1)
        XCTAssertEqual(try call("find_photos_with_issue", #"{"issue":"out_of_focus"}"#)["total_matching"]?.intValue, 1)

        let bursts = try call("get_culling_recommendations", #"{"kind":"best_of_bursts"}"#)
        XCTAssertEqual(bursts["photo_ids"]?.arrayValue, [.int(ids[0])])
        let best = try call("get_culling_recommendations", #"{"kind":"best","count":10}"#)
        XCTAssertFalse(best["photo_ids"]?.arrayValue?.contains(.int(ids[2])) ?? true)     // rejects are never recommended

        let metadata = try call("get_photo_metadata", "{\"photo_id\":\(ids[0])}")
        XCTAssertEqual(metadata["path"]?.stringValue, "/shoot/IMG_1.CR3")
        XCTAssertEqual(metadata["score_breakdown"]?["sharpness"]?.intValue, 90)
        XCTAssertEqual(metadata["edit"]?["masks"]?.intValue, 0)

        XCTAssertEqual(try call("list_adjustments")["adjustments"]?.arrayValue?.count, Adjustments.all.count)
        XCTAssertEqual(try call("list_presets", #"{"category":"film"}"#)["presets"]?.arrayValue?.count, 2)
    }

    func testEditsAreUndoableStepsAndInputsAreValidated() throws {
        let result = try call("apply_adjustments",
                              "{\"photo_ids\":[\(ids[0]),\(ids[1]),9999],\"adjustments\":{\"exposure\":0.4,\"contrast\":500}}")
        XCTAssertEqual(result["changed"]?.intValue, 2)
        XCTAssertEqual(result["unknown_photo_ids"]?.arrayValue, [.number(9999)])

        let stored = try XCTUnwrap(catalogue.edit(photoID: ids[0]))
        let settings = try JSONDecoder().decode(EditSettings.self, from: stored.settings)
        XCTAssertEqual(settings[.exposure], 0.4)
        XCTAssertEqual(settings[.contrast], 100)                    // clamped to the slider's range
        var history = try JSONDecoder().decode(EditHistory.self, from: XCTUnwrap(stored.history))
        XCTAssertEqual(history.steps.map(\.label), ["Original", "Claude: Adjustments"])
        XCTAssertEqual(history.undo(), EditSettings())              // the user can undo it

        // A second edit builds on the first; an existing edit's other settings are kept.
        _ = try call("apply_preset", "{\"photo_ids\":[\(ids[0])],\"preset\":\"faded film\",\"strength\":0.5}")
        _ = try call("apply_retouching", "{\"photo_ids\":[\(ids[0])],\"settings\":{\"portrait.skinSmoothing\":30}}")
        let after = try JSONDecoder().decode(EditSettings.self, from: XCTUnwrap(catalogue.edit(photoID: ids[0])).settings)
        XCTAssertEqual(after[.exposure], 0.4)
        XCTAssertEqual(after[.grain], 17.5)                         // preset value 35 at half strength
        XCTAssertEqual(after.retouch[.skinSmoothing], 30)

        // Invalid requests change nothing and explain why.
        XCTAssertThrowsError(try call("apply_adjustments", "{\"photo_ids\":[\(ids[2])],\"adjustments\":{\"magic\":5}}")) {
            XCTAssertTrue("\($0)".contains("magic"))
        }
        XCTAssertNil(try catalogue.edit(photoID: ids[2]))
        XCTAssertThrowsError(try call("apply_adjustments", #"{"photo_ids":[],"adjustments":{"exposure":1}}"#))
        XCTAssertThrowsError(try call("apply_preset", "{\"photo_ids\":[\(ids[0])],\"preset\":\"nope\"}"))
        XCTAssertThrowsError(try call("apply_retouching", "{\"photo_ids\":[\(ids[0])],\"settings\":{\"portrait.noseJob\":50}}"))
        XCTAssertThrowsError(try call("set_rating", "{\"photo_ids\":[\(ids[0])],\"rating\":9}"))
        XCTAssertThrowsError(try call("delete_photos", "{\"photo_ids\":[\(ids[0])]}"))
    }

    func testRatingsCategoriesPresetsAndInterfaceActions() throws {
        _ = try call("set_rating", "{\"photo_ids\":[\(ids[0])],\"rating\":5}")
        XCTAssertEqual(try catalogue.photo(id: ids[0])?.rating, 5)

        _ = try call("set_culling_category", "{\"photo_ids\":[\(ids[1])],\"category\":\"reject\"}")
        XCTAssertEqual(try catalogue.cullingUserCategories(), [ids[1]: "reject"])
        XCTAssertEqual(try catalogue.photoCount(), 4)               // rejecting removes nothing

        _ = try call("create_preset", #"{"name":"Teal Mood","category":"editorial","adjustments":{"contrast":20,"saturation":-10}}"#)
        let saved = PresetLibrary(fileURL: directory.appendingPathComponent("Presets.json")).userPresets
        XCTAssertEqual(saved.map(\.name), ["Teal Mood"])
        XCTAssertEqual(saved.first?.content.values, ["contrast": 20, "saturation": -10])

        // Interface tools need the application.
        XCTAssertThrowsError(try call("select_photos", "{\"photo_ids\":[\(ids[0])]}"))
        var selected: [Int64] = []
        host.onSelectPhotos = { selected = $0 }
        _ = try call("select_photos", "{\"photo_ids\":[\(ids[0]),\(ids[3]),777]}")
        XCTAssertEqual(selected, [ids[0], ids[3]])
        XCTAssertThrowsError(try call("get_image_statistics", "{\"photo_id\":\(ids[0])}"))       // no provider supplied

        let describedInput = try XCTUnwrap(JSONValue.parse(Data(
            "{\"photo_ids\":[\(ids[0]),\(ids[1])],\"adjustments\":{\"exposure\":0.3,\"hsl.orange.saturation\":-10},\"reason\":\"Skin is too warm.\"}".utf8)))
        let description = host.describe(tool: "apply_adjustments", input: describedInput)
        XCTAssertEqual(description, "Apply Exposure +0.3, Orange -10 to 2 photographs (IMG_1.CR3, IMG_2.CR3). Reason: Skin is too warm.")
    }

    func testMCPQueueNeverAppliesChangesAndTheQueueCanBeResolved() async throws {
        let queueing = QueueingHost(base: host, catalogue: catalogue)
        let server = MCPServer(dispatcher: ToolDispatcher(host: queueing) { _, _, _ in true })

        let read = await server.handle(Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_session_info","arguments":{}}}"#.utf8))
        XCTAssertTrue(read?["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue?.contains("\"photographs\":4") ?? false)

        let request = "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"set_rating\",\"arguments\":{\"photo_ids\":[\(ids[0])],\"rating\":5}}}"
        let queued = await server.handle(Data(request.utf8))
        XCTAssertTrue(queued?["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue?.contains("\"queued\":true") ?? false)
        XCTAssertEqual(try catalogue.photo(id: ids[0])?.rating, 0)          // not applied

        let pending = try catalogue.assistantRequests()
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending[0].tool, "set_rating")
        XCTAssertEqual(pending[0].description, "Set the rating of 1 photograph (IMG_1.CR3) to 5 star(s).")

        // Approving in the application performs it with the real host and records the outcome.
        let result = try host.perform(tool: pending[0].tool, input: XCTUnwrap(JSONValue.parse(Data(pending[0].input.utf8))))
        XCTAssertTrue(try catalogue.resolveAssistantRequest(id: pending[0].id, status: "approved", result: result.text))
        XCTAssertEqual(try catalogue.photo(id: ids[0])?.rating, 5)
        XCTAssertTrue(try catalogue.assistantRequests().isEmpty)
        XCTAssertFalse(try catalogue.resolveAssistantRequest(id: pending[0].id, status: "denied", result: nil))   // only once
        XCTAssertEqual(try catalogue.assistantRequests(status: nil).first?.status, "approved")
    }
}
