# Phase 2 report

## How the editing engine is built

- **Edit model** (`RosinaDevelop`): one `EditSettings` value per photograph —
  scalar adjustments, tone curves, crop, rotation, profile and masks. It is
  saved as JSON in the catalogue (`edits` table, schema version 2) together
  with the history. The original file is never written.
- **Colour maths** (`RosinaDevelop`): contrast, highlights, shadows, whites,
  blacks, curves, HSL, mixer, grading, calibration, vibrance, saturation and
  profiles are pure Swift functions. They are baked into a 32³ colour lookup
  table, which the renderer applies on the GPU.
- **Renderer** (`RosinaRender`): Core Image. Order: noise reduction → exposure
  and white balance in linear light → lookup table → masks → texture, clarity,
  sharpening → geometry → vignette → grain. The Develop preview renders a
  2560-pixel proxy; export renders the full-resolution original.
- **Export** (`RosinaExport`): destination paths come from `ExportPlanner`,
  which refuses any path that is an original photograph or an existing file.

## Verification status

Written in a Linux environment without macOS, Xcode or Apple frameworks.

| Part | Status |
| --- | --- |
| `RosinaDevelop` (edit model, colour maths, curves, geometry, mask maths, history) | Compiled and unit-tested on Linux: 20 tests pass |
| `RosinaCatalogue` edit storage (schema v2) | Compiled and unit-tested on Linux: 3 new tests pass |
| `RosinaExport` naming templates and overwrite safety | Compiled and unit-tested on Linux: 4 tests pass |
| `RosinaRender` (RAW decode, Core Image pipeline, Vision masks) | **Not compiled.** Syntax check only |
| `RosinaExport` file writer | **Not compiled.** Syntax check only |
| Develop and Export workspaces (SwiftUI) | **Not compiled, never launched.** Syntax check only |
| Any real photograph, including R6 Mark II CR3 | **Not tested** |

Total: 43 unit tests, 0 failures (16 from Phase 1, 27 new).

What the tests establish: every colour slider changes the image and keeps
values in range; tone sliders are monotonic and act on the intended tonal
region; saturation −100 yields grey at the same luminance; HSL changes only the
targeted hue; curves pass through their points without overshoot; the lookup
table has the layout Core Image expects; crop, straighten and perspective
geometry stay inside the image; history undo / redo / jump loses nothing;
exports cannot target an original or an existing file.

What they do not establish: that the Core Image layer applies that maths
correctly, how the result looks on a real photograph, or performance.

## Not delivered in Phase 2

These were in the Phase 2 scope of the brief and are **not** built:

- **LibRaw.** RAW files are decoded by Apple's RAW engine (`CIRAWFilter`), so
  camera support is whatever the installed macOS supports. No LibRaw, no C++.
- **Lens distortion and chromatic aberration correction.** Only vignetting.
- **Masks: sky, skin, hair, clothing, brush.** Sky, skin, hair and clothing
  need segmentation models (planned with the AI phases). Brush is not built.
- **AI denoising.** Only conventional noise reduction.
- **DNG and PSD export.**
- **Camera-specific colour profiles.** The five profiles are Rosina looks, not
  per-camera calibrations.

## Known limitations

- Dehaze is a simplified global version, not a local haze estimate.
- Gradient masks are positioned with sliders, not by dragging on the image.
- Exposure and white balance are applied after Apple's RAW conversion, so
  highlight recovery is limited to what that conversion preserves.
- Library thumbnails and the loupe show the unedited photograph.
- Edits cannot yet be copied to other photographs or applied in batches.
- Replacing the Undo menu means ⌘Z no longer undoes typing in text fields.
- The crop tool shows the fitted image only (no zoom while cropping).
- Preview sharpening and noise reduction are judged on the 2560-pixel proxy
  and may look slightly different at full resolution.

## First checks to make on a Mac

1. Build in Xcode and fix compiler errors (Phase 1 and Phase 2 code).
2. Run `./Scripts/test.sh`.
3. Open a CR3 in Develop. Move each Basic slider and confirm the direction is
   right, especially Temperature and Tint.
4. Add a linear gradient mask with the overlay on; confirm angle 0 covers the
   top of the frame.
5. Crop, straighten and rotate; export; confirm the file matches the preview.
6. Export a JPEG into the same folder as its original and confirm the original
   is untouched and the export has a numbered name.
7. Quit and relaunch; confirm edits and history are restored.

## Next milestone: Phase 3

Assisted Culling: sharpness and focus analysis, exposure scoring, face and
closed-eye detection, duplicate and burst grouping, quality scores, the five
selection categories and the AI model manager. As before, the first Mac build
should happen before that work is trusted.
