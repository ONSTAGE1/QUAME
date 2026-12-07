import XCTest
@testable import RosinaDevelop

final class SettingsGroupTests: XCTestCase {
    func testEveryAdjustmentHasAGroup() {
        XCTAssertEqual(SettingsGroup.group(of: .temperature), .whiteBalance)
        XCTAssertEqual(SettingsGroup.group(of: .shadows), .basicTone)
        XCTAssertEqual(SettingsGroup.group(of: .clarity), .presence)
        XCTAssertEqual(SettingsGroup.group(of: .hsl(.blue, .hue)), .hsl)
        XCTAssertEqual(SettingsGroup.group(of: .mixer(output: .red, input: .green)), .colorMixer)
        XCTAssertEqual(SettingsGroup.group(of: .gradingHue(.shadows)), .colorGrading)
        XCTAssertEqual(SettingsGroup.group(of: .calibrationHue(.red)), .calibration)
        XCTAssertEqual(SettingsGroup.group(of: .sharpenRadius), .detail)
        XCTAssertEqual(SettingsGroup.group(of: .grain), .effects)
        XCTAssertEqual(SettingsGroup.group(of: .straighten), .geometry)
        XCTAssertFalse(SettingsGroup.defaultSelection.contains(.geometry))
        XCTAssertFalse(SettingsGroup.defaultSelection.contains(.masks))
        XCTAssertTrue(SettingsGroup.defaultSelection.contains(.basicTone))
    }

    func testApplyingCopiesOnlyTheChosenGroups() {
        var source = EditSettings()
        source[.exposure] = 1
        source[.temperature] = 20
        source[.straighten] = 3
        source.crop = CropRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        source.curves.master = [CurvePoint(x: 0.5, y: 0.6)]
        source.profile = .vivid
        source.masks = [Mask(kind: .radialGradient)]
        source.retouch[.skinSmoothing] = 30
        source.retouch[.objectRemoval] = [BrushStroke(points: [CurvePoint(x: 0.5, y: 0.5)], radius: 0.01)]

        var target = EditSettings()
        target[.exposure] = -2          // will be replaced (source's value)
        target[.vibrance] = 15          // outside the copied groups: kept
        target[.temperature] = -10      // white balance not copied: kept

        let result = target.applying([.basicTone, .toneCurve, .profile, .masks, .retouching], from: source)
        XCTAssertEqual(result[.exposure], 1)
        XCTAssertEqual(result[.contrast], 0)                  // source's default replaces too
        XCTAssertEqual(result[.vibrance], 15)
        XCTAssertEqual(result[.temperature], -10)
        XCTAssertEqual(result[.straighten], 0)
        XCTAssertEqual(result.crop, .full)
        XCTAssertEqual(result.curves, source.curves)
        XCTAssertEqual(result.profile, .vivid)
        XCTAssertEqual(result.masks.count, 1)
        XCTAssertNotEqual(result.masks[0].id, source.masks[0].id)
        XCTAssertEqual(result.masks[0].kind, .radialGradient)
        XCTAssertEqual(result.retouch[.skinSmoothing], 30)
        XCTAssertTrue(result.retouch[.objectRemoval].isEmpty)  // brush strokes not chosen

        let all = EditSettings().applying(Set(SettingsGroup.allCases), from: source)
        XCTAssertEqual(all[.straighten], 3)
        XCTAssertEqual(all.crop, source.crop)
        XCTAssertEqual(all.retouch[.objectRemoval].count, 1)
        XCTAssertEqual(target.applying([], from: source), target)
    }
}
