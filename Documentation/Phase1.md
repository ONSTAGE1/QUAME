# Phase 1 report

## Verification status

Phase 1 was written in a Linux cloud environment with no macOS, Xcode or
Apple frameworks available. That determines what has and has not been verified.

| Part | Status |
| --- | --- |
| `RosinaCatalogue` (SQLite catalogue) | Compiled and unit-tested with Swift 6.0.3 on Linux: 8 tests pass |
| `RosinaLibrary` file detection and import | Compiled and unit-tested on Linux: 8 tests pass |
| `RosinaLibrary` ImageIO metadata reader and thumbnail generator | **Not compiled.** ImageIO exists only on Apple platforms |
| `Rosina` app target (SwiftUI / AppKit, about 1,900 lines) | **Not compiled, never launched.** Passes a Swift syntax check only |
| `Rosina.xcodeproj` | **Written by hand, never opened in Xcode.** Internal references checked by script |
| Real photographs (Canon EOS R6 Mark II CR3, JPEG) | **Not tested.** No photographs were available |

So the first build on a Mac is the real compile step for the interface. Expect
to fix some compiler errors there before the app runs.

### Unit test results (Linux, Swift 6.0.3)

16 tests, 0 failures.

- `CatalogueTests` (8): stores references and metadata; ignores a path already
  catalogued; ratings and labels including clamping; search and every filter;
  sorting; folders and cameras; remove from catalogue; persistence across
  reopening the database file.
- `ImageFileTypeTests` (5): CR3 and JPEG detected by content; files that only
  have a photo extension are rejected; other formats; extensions.
- `ImportServiceTests` (3): recursive folder import with a byte-for-byte check
  that no file in the source folder was changed, added or removed; re-import
  does not duplicate; single-file import and cancellation.

The import tests use files containing only the format signature bytes, not
real photographs.

## First checks to make on a Mac

1. Open `Rosina.xcodeproj`, build, and fix any compiler errors.
2. Run `./Scripts/test.sh` (this also compiles the ImageIO code).
3. Import a folder of EOS R6 Mark II CR3 + JPEG files. Confirm thumbnails,
   EXIF in the info panel, and the full-resolution loupe.
4. Rate and label some photographs, quit, relaunch, confirm they persisted.
5. Confirm the originals' modification dates are unchanged.

## Known limitations

- RAW decoding uses Apple's ImageIO, so camera support equals what the
  installed macOS supports. LibRaw arrives in Phase 2.
- The app is not sandboxed and not notarised (local development build).
- If an original is moved or renamed outside Rosina, its catalogue entry shows
  "Original file not found"; there is no relink yet.
- Up/down arrow navigation and very large catalogues (tens of thousands of
  photographs) load the whole filtered list into memory; no paging yet.
- No date or lens filter controls yet (lens is searchable by text).
- Not in Phase 1 by design: collections, smart collections, keywords,
  descriptions, flags, reject, duplicate detection, batch rename.
- No app icon.
- 100% zoom assumes the display's scale at the time the image is shown.

## Next milestone: Phase 2

RAW decoding with LibRaw, the non-destructive edit model stored in the
catalogue, the Core Image / Metal rendering pipeline, the Develop workspace
(basic, colour, detail, optics, crop, masking, history) and the Export engine.
Before starting it, Phase 1 should be built and exercised on a Mac with real
R6 Mark II files, and any compile or behaviour fixes folded back in.
