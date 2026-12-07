import XCTest
import RosinaDevelop
@testable import RosinaPresets

final class PresetTests: XCTestCase {
    func testCaptureKeepsLookAndLeavesOutFramingMasksAndRetouching() {
        var edit = EditSettings()
        edit[.contrast] = 30
        edit[.straighten] = 4
        edit.crop = CropRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        edit.masks = [Mask(kind: .radialGradient)]
        edit.retouch[.skinSmoothing] = 50
        edit.profile = .vivid
        let preset = Preset.capture(edit, name: "Look", category: .fashion)
        XCTAssertEqual(preset.content.values, ["contrast": 30])
        XCTAssertEqual(preset.content.profile, .vivid)
        XCTAssertNil(preset.content.curves)

        // Applying it to another photograph leaves that photograph's own framing alone.
        var other = EditSettings()
        other.crop = CropRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        other[.straighten] = -2
        other[.vibrance] = 15
        preset.apply(to: &other)
        XCTAssertEqual(other[.contrast], 30)
        XCTAssertEqual(other[.vibrance], 15)                // not mentioned by the preset: kept
        XCTAssertEqual(other[.straighten], -2)
        XCTAssertEqual(other.crop, CropRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6))
        XCTAssertTrue(other.masks.isEmpty)
        XCTAssertTrue(other.retouch.isDefault)
        XCTAssertEqual(other.profile, .vivid)
    }

    func testStrength() {
        let preset = Preset(name: "P", category: .film, content: PresetContent(
            values: ["contrast": 40, "sharpenRadius": 2, "grading.shadows.hue": 210, "grading.shadows.saturation": 20],
            curves: { var c = ToneCurves(); c.master = [CurvePoint(x: 0.5, y: 0.7)]; return c }()))
        var half = EditSettings()
        preset.apply(to: &half, strength: 0.5)
        XCTAssertEqual(half[.contrast], 20)
        XCTAssertEqual(half[.sharpenRadius], 1.5)                   // scaled from its default of 1, not from 0
        XCTAssertEqual(half[.gradingHue(.shadows)], 210)            // a hue is not an amount
        XCTAssertEqual(half[.gradingSaturation(.shadows)], 10)
        XCTAssertEqual(half.curves.master[0].y, 0.6, accuracy: 1e-9)

        var none = EditSettings()
        none[.contrast] = 5
        preset.apply(to: &none, strength: 0)
        XCTAssertEqual(none[.contrast], 5)

        var over = EditSettings()
        preset.apply(to: &over, strength: 5)
        XCTAssertEqual(over[.contrast], 100)                        // clamped to the slider's range
    }

    func testBuiltInPresetsAreValid() {
        XCTAssertEqual(BuiltInPresets.all.count, 16)
        XCTAssertEqual(Set(BuiltInPresets.all.map(\.id)).count, 16)
        for category in PresetCategory.allCases {
            XCTAssertEqual(BuiltInPresets.all.filter { $0.category == category }.count, 2, category.rawValue)
        }
        for preset in BuiltInPresets.all {
            XCTAssertTrue(preset.isBuiltIn)
            for (key, value) in preset.content.values {
                let descriptor = Adjustments.descriptor(AdjustmentID(key))
                XCTAssertNotNil(descriptor, "\(preset.name): unknown adjustment \(key)")
                XCTAssertTrue(descriptor?.range.contains(value) ?? false, "\(preset.name): \(key) out of range")
            }
            var settings = EditSettings()
            preset.apply(to: &settings)
            XCTAssertFalse(ColorTransform(settings).isIdentity && settings[.grain] == 0 && settings[.sharpening] == 0,
                           "\(preset.name) changes nothing")
        }
    }

    func testLibraryPersistsAndSharesPresets() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rosina-presets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Presets.json")

        var library = PresetLibrary(fileURL: url)
        XCTAssertTrue(library.userPresets.isEmpty)
        try library.add(Preset(name: "Mine", category: .wedding, content: PresetContent(values: ["contrast": 12])))
        try library.add(Preset(name: "R6 Base", category: .studio, content: PresetContent(values: ["sharpening": 40])))
        let mine = library.userPresets[0], base = library.userPresets[1]
        try library.setCameraModel("Canon EOS R6m2", forPresetID: base.id)
        try library.setCameraModel("Canon EOS R6m2", forPresetID: mine.id)      // a camera has one profile

        let reloaded = PresetLibrary(fileURL: url)
        XCTAssertEqual(reloaded.userPresets.map(\.name), ["Mine", "R6 Base"])
        XCTAssertEqual(reloaded.cameraProfile(for: "Canon EOS R6m2")?.name, "Mine")
        XCTAssertNil(reloaded.cameraProfile(for: "Canon EOS R5"))
        XCTAssertNil(reloaded.cameraProfile(for: nil))
        XCTAssertEqual(reloaded.presets(in: .wedding).count, 3)
        XCTAssertEqual(reloaded.all.count, 18)

        // Export and import round trip; unknown settings from a newer version are dropped.
        let shared = try PresetLibrary.importPreset(from: PresetLibrary.exportData(mine))
        XCTAssertEqual(shared.content, mine.content)
        XCTAssertNotEqual(shared.id, mine.id)
        XCTAssertNil(shared.cameraModel)
        let future = Data(#"{"id":"51A0E000-0000-4000-8000-000000000999","name":"X","category":"film","isBuiltIn":true,"content":{"values":{"contrast":9,"futureSlider":3,"straighten":5}}}"#.utf8)
        let imported = try PresetLibrary.importPreset(from: future)
        XCTAssertEqual(imported.content.values, ["contrast": 9])
        XCTAssertFalse(imported.isBuiltIn)

        try library.remove(id: mine.id)
        XCTAssertEqual(PresetLibrary(fileURL: url).userPresets.map(\.name), ["R6 Base"])
        XCTAssertTrue(PresetLibrary(fileURL: directory.appendingPathComponent("missing.json")).userPresets.isEmpty)
    }
}

final class XMPImportTests: XCTestCase {
    private let xmp = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
       crs:PresetType="Normal" crs:Version="15.0" crs:ProcessVersion="11.0"
       crs:Exposure2012="+0.35" crs:Contrast2012="+22" crs:Highlights2012="-40" crs:Shadows2012="+18"
       crs:Vibrance="0" crs:Saturation="-12" crs:Clarity2012="+250"
       crs:HueAdjustmentOrange="-8" crs:SaturationAdjustmentBlue="+15" crs:LuminanceAdjustmentAqua="-5"
       crs:SplitToningShadowHue="215" crs:SplitToningShadowSaturation="12"
       crs:GrainAmount="30" crs:LensProfileEnable="1" crs:PerspectiveUpright="2" crs:AutoLateralCA="0">
       <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">Moody Teal</rdf:li></rdf:Alt></crs:Name>
       <crs:ToneCurvePV2012><rdf:Seq>
        <rdf:li>0, 12</rdf:li><rdf:li>128, 132</rdf:li><rdf:li>255, 250</rdf:li>
       </rdf:Seq></crs:ToneCurvePV2012>
       <crs:ToneCurvePV2012Red><rdf:Seq><rdf:li>0, 0</rdf:li><rdf:li>255, 255</rdf:li></rdf:Seq></crs:ToneCurvePV2012Red>
      </rdf:Description>
     </rdf:RDF>
    </x:xmpmeta>
    """

    func testTranslatesKnownSettingsAndReportsTheRest() throws {
        let result = try XMPImport.importPreset(from: Data(xmp.utf8), fallbackName: "File Name")
        let preset = result.preset
        XCTAssertEqual(preset.name, "Moody Teal")
        XCTAssertEqual(preset.content.values["exposure"], 0.35)
        XCTAssertEqual(preset.content.values["contrast"], 22)
        XCTAssertEqual(preset.content.values["highlights"], -40)
        XCTAssertEqual(preset.content.values["saturation"], -12)
        XCTAssertEqual(preset.content.values["clarity"], 100)                  // clamped to Rosina's range
        XCTAssertNil(preset.content.values["vibrance"])                        // zero: not stored
        XCTAssertEqual(preset.content.values["hsl.orange.hue"], -8)
        XCTAssertEqual(preset.content.values["hsl.blue.saturation"], 15)
        XCTAssertEqual(preset.content.values["hsl.aqua.luminance"], -5)
        XCTAssertEqual(preset.content.values["grading.shadows.hue"], 215)
        XCTAssertEqual(preset.content.values["grain"], 30)

        let curve = try XCTUnwrap(preset.content.curves)
        XCTAssertEqual(curve.master.count, 3)
        XCTAssertEqual(curve.master[0].y, 12.0 / 255, accuracy: 1e-9)
        XCTAssertTrue(curve.red.isEmpty)                                       // straight line: no curve

        // Settings Rosina cannot translate are named; zero-valued and housekeeping ones are not.
        XCTAssertEqual(result.unsupported, ["LensProfileEnable", "PerspectiveUpright"])

        // The translated preset really changes an image.
        var settings = EditSettings()
        preset.apply(to: &settings)
        XCTAssertFalse(ColorTransform(settings).isIdentity)
    }

    func testFallbackNameMonochromeAndRejection() throws {
        let mono = #"<rdf:Description crs:ConvertToGrayscale="True" crs:Contrast2012="10"/>"#
        let result = try XMPImport.importPreset(from: Data(mono.utf8), fallbackName: "BW", category: .editorial)
        XCTAssertEqual(result.preset.name, "BW")
        XCTAssertEqual(result.preset.content.profile, .monochrome)
        XCTAssertEqual(result.preset.category, .editorial)
        XCTAssertThrowsError(try XMPImport.importPreset(from: Data("<x>not a preset</x>".utf8), fallbackName: "x"))
        XCTAssertThrowsError(try XMPImport.importPreset(from: Data(#"<d crs:Version="15.0"/>"#.utf8), fallbackName: "x"))
    }
}

final class ReferenceMatchTests: XCTestCase {
    /// A simple image: a brightness ramp with a colour multiplier.
    private func image(gain: Double = 1, lift: Double = 0, r: Double = 1, g: Double = 1, b: Double = 1,
                       saturation: Double = 0.3, shadowBlue: Double = 0) -> ImageStatistics {
        var bytes: [UInt8] = []
        let count = 400
        for index in 0..<count {
            let base = min(max(Double(index) / Double(count - 1) * gain + lift, 0), 1)
            // Alternate two complementary tints so the image has saturation but no overall cast.
            let tint = index % 2 == 0 ? saturation : -saturation
            // `shadowBlue` adds blue to the darker half only.
            let blueBoost = index < count / 2 ? shadowBlue * 0.2 : 0
            let channels = [base * (1 + tint) * r, base * g, base * (1 - tint) * b + blueBoost]
            for channel in channels { bytes.append(UInt8(min(max(channel, 0), 1) * 255)) }
            bytes.append(255)
        }
        return ImageStatistics(rgba: bytes, pixelCount: count)!
    }

    func testIdenticalImagesNeedNoChange() {
        let recipe = ReferenceMatch.recipe(reference: image(), target: image())
        XCTAssertTrue(recipe.content.values.isEmpty)
        XCTAssertTrue(recipe.explanation.isEmpty)
    }

    func testEachDifferenceProducesTheMatchingAdjustmentInTheRightDirection() {
        let neutral = image()
        func value(_ reference: ImageStatistics, _ id: AdjustmentID, target: ImageStatistics? = nil) -> Double {
            ReferenceMatch.recipe(reference: reference, target: target ?? neutral).content.values[id.rawValue] ?? 0
        }
        XCTAssertGreaterThan(value(image(gain: 1, lift: 0.2), .exposure), 0.1)          // brighter reference
        XCTAssertLessThan(value(image(gain: 0.6), .exposure), -0.1)                     // darker reference
        XCTAssertLessThan(value(image(gain: 0.5, lift: 0.25), .contrast), -10)          // flatter reference
        XCTAssertGreaterThan(value(image(gain: 0.5, lift: 0.25), .blacks), 10)          // lifted blacks
        XCTAssertGreaterThan(value(image(r: 1.15, b: 0.85), .temperature), 10)          // warmer reference
        XCTAssertLessThan(value(image(r: 0.85, b: 1.15), .temperature), -10)            // cooler reference
        XCTAssertLessThan(value(image(g: 1.15), .tint), -5)                             // greener reference
        XCTAssertGreaterThan(value(image(saturation: 0.6), .saturation), 10)            // more colourful
        XCTAssertLessThan(value(image(saturation: 0.05), .saturation), -10)             // more muted
        // The proposal is symmetric: swapping the two images reverses it.
        XCTAssertLessThan(value(neutral, .temperature, target: image(r: 1.15, b: 0.85)), -10)

        // An overall warm cast is a white-balance matter, not colour grading.
        let warm = ReferenceMatch.recipe(reference: image(r: 1.15, b: 0.85), target: neutral)
        XCTAssertTrue(warm.explanation.contains("The reference is warmer."))
        XCTAssertNil(warm.content.values["grading.shadows.saturation"])

        // Blue only in the shadows becomes a blue shadow tint.
        let tinted = ReferenceMatch.recipe(reference: image(shadowBlue: 1), target: neutral)
        let hue = tinted.content.values["grading.shadows.hue"] ?? -1
        XCTAssertTrue(hue >= 200 && hue <= 280, "expected a blue hue, got \(hue)")
        XCTAssertGreaterThan(tinted.content.values["grading.shadows.saturation"] ?? 0, 5)
        XCTAssertTrue(tinted.explanation.contains("The reference's shadows carry a colour tint."))
    }

    func testRecipeIsAlwaysWithinSliderRangesAndApplicable() {
        let extreme = ReferenceMatch.recipe(reference: image(gain: 1, lift: 0.6, r: 1.6, b: 0.3, saturation: 0.9),
                                            target: image(gain: 0.15, saturation: 0.01))
        for (key, value) in extreme.content.values {
            let descriptor = try? XCTUnwrap(Adjustments.descriptor(AdjustmentID(key)))
            XCTAssertTrue(descriptor?.range.contains(value) ?? false, "\(key) = \(value)")
        }
        var settings = EditSettings()
        Preset(name: "Match", category: .film, content: extreme.content).apply(to: &settings)
        XCTAssertFalse(settings.isDefault)
        XCTAssertNil(ImageStatistics(rgba: [], pixelCount: 0))
    }
}
