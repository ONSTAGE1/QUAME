# Phase 3 report

## How Assisted Culling works

1. **Analysis** (`CullingAnalyzer`, Mac-only). Each photograph is decoded to
   2048 pixels and measured: tile-based sharpness, gradient direction (to tell
   motion blur from defocus), brightness and clipping, and a 64-bit look-alike
   hash. Apple's Vision framework, running on the Mac, finds faces, eye
   outlines, face quality and the main subject. The measurements are stored
   in the catalogue (`culling` table, schema version 3).
2. **Scoring** (`Scoring`). Sharpness, exposure, composition and — when there
   are faces — expression are each scored 0–1 and combined with the user's
   weights into a 0–100 score. Without faces the expression weight is ignored.
3. **Grouping** (`Culling.evaluate`). Frames within 1.5 s of each other form
   a burst; look-alike frames within 60 s are grouped as similar.
4. **Categories.** Technical failures (out of focus, motion blur, badly over-
   or underexposed) → Reject. In a group, the best usable frame is the
   recommendation and the rest → Duplicates. Otherwise score ≥ 72 → Rosina
   Select, ≥ 55 → Excellent, else Review. Closed eyes always → Review.
5. **Decisions.** The photographer's category overrides Rosina's and is saved
   separately from the analysis. Changing weights re-scores instantly from
   the stored measurements; no re-analysis is needed.

## Verification status

Written in a Linux environment without macOS, Xcode or Apple frameworks.

| Part | Status |
| --- | --- |
| Pixel analysis, eye geometry, scoring, grouping, categories, recommendations | Compiled and unit-tested on Linux: 16 tests pass |
| Catalogue storage for analyses and decisions (schema v3) | Compiled and unit-tested on Linux: 1 new test passes |
| `CullingAnalyzer` (image decode, Apple Vision) | **Not compiled.** Syntax check only |
| Culling workspace (SwiftUI) | **Not compiled, never launched.** Syntax check only |
| Any real photograph | **Not tested** |

Total: 60 unit tests, 0 failures (43 from Phases 1–2, 17 new).

The pixel tests use synthetic images (random detail, box-blurred to imitate
defocus, blurred in one direction to imitate motion). They establish that
the measures move the right way: sharpness falls as blur increases, a sharp
subject on a soft background still counts as sharp, one-directional blur is
told apart from defocus, and look-alike frames hash close together.

**They do not establish that the thresholds are right for real photographs.**
Every numeric threshold — what counts as out of focus, when eyes count as
closed, the score cut-offs — is an initial estimate. Expect to tune them
against real EOS R6 Mark II sessions before trusting the recommendations.

## Not delivered in Phase 3

- **Facial expression recognition.** There is no smile or expression
  classifier. The "expression" score combines eye openness, Apple's face
  capture quality and how far the head is turned.
- **A trained ranking model.** "AI ranking" here is face and subject
  detection by Apple's on-device models plus hand-written scoring rules; no
  model has been trained on photographers' selections.
- **AI model manager.** Moved to Phase 4. Phase 3 uses only Apple's built-in
  Vision models, so there was nothing for a manager to load or unload.
- **Culling settings in the interface.** Burst interval, similarity distance
  and score cut-offs are fixed defaults in `CullingSettings`.

## Known limitations

- High-ISO noise raises the sharpness measure, so a noisy soft frame can
  score as sharper than it is.
- Strongly one-directional subjects (blinds, fences) can be mistaken for
  motion blur.
- Composition is a simple rule: subject near the centre or a thirds point,
  and not touching the frame edge.
- Eye openness depends on Vision's eye outline; sunglasses, profile views
  and small faces are unreliable. Undetected eyes are not reported as closed.
- Grouping compares each frame only with the one before it in time.
- Analysing a RAW session decodes every file; expect roughly a second per
  photograph (unmeasured).
- Culling categories are not yet available as a Library filter.

## First checks to make on a Mac

1. Build, fix compiler errors, run `./Scripts/test.sh`.
2. Import a real session; confirm analysis starts and completes.
3. Check a known burst is grouped and the frame you would pick is "Best".
4. Check known blinks are flagged, and known soft frames land in Reject.
5. Move the weight sliders; confirm scores and categories update at once.
6. Override some categories, quit, relaunch; confirm they persist.
7. Note where recommendations disagree with your judgement — that is the
   data needed to tune the thresholds.

## Next milestone: Phase 4

Portrait AI: skin detection and natural retouching, plus the AI model
manager. This is the first phase that needs trained models, which cannot be
produced or validated without a Mac (Core ML) and real portrait photographs.
