# Rosina status

All eight phases of the brief have been written. This page is the honest
summary of where that leaves the project.

## The one thing to know

**Rosina has never been compiled as an application or run.** It was written
in a Linux environment without macOS, Xcode, Metal, Core Image, Core ML,
Vision or SwiftUI, and without a single real photograph.

| Layer | Lines (approx.) | State |
| --- | --- | --- |
| Logic: catalogue, import, edit model, colour maths, geometry, culling, presets, Claude tools, MCP | 5,000 | Compiled; 94 unit tests pass (about 2,100 lines of tests) |
| Apple-framework code: RAW decode, rendering, retouching, export writer, Vision analysis, Core ML, Keychain | 1,600 | Syntax-checked only |
| Interface: every workspace and panel | 5,900 | Syntax-checked only |
| Xcode project file | — | Written by hand; never opened in Xcode |

The first build on a Mac will produce compiler errors, probably many. That
is normal for this much uncompiled code and each is usually a small fix, but
until it is done nothing visible is known to work.

## What is solid

The tested layer is real and does what its tests say: the catalogue never
writes to originals; edits are stored as settings with full undo history;
every colour control changes the image in the intended direction and stays
in range; exports cannot overwrite an original or an existing file; culling
groups, scores and recommends consistently; Claude cannot run a modifying
tool without approval and has no destructive tool at all.

## What the brief asked for that is not built

- **LibRaw and C++ RAW processing.** RAW decoding uses Apple's engine.
- **Custom AI models of any kind**, and the Python/PyTorch training
  pipeline. Portrait, Hair, Fabric and Magic Studio use classical image
  processing plus Apple's built-in detection.
- **Generative features:** generative fill, image expansion, reflection
  removal, AI upscaling, AI denoising.
- **Garment reshaping:** straightening shirts, suits, collars, lapels, ties,
  sleeves.
- **Hairline and hair-edge refinement; hair, skin, sky and clothing
  segmentation masks; brush masks in Develop.**
- **Lens distortion and chromatic aberration correction; camera-specific
  colour profiles; DNG and PSD export.**
- **Library:** collections, smart collections, keywords, descriptions,
  flags, date and lens filters, duplicate finder, batch rename.
- **Facial expression recognition** in culling.
- **Camera testing.** Nothing has been tested with any camera's files.

Each per-phase report lists these in context with the smaller limitations.

## Recommended next steps

1. Build in Xcode on a Mac and work through the compiler errors.
2. Run the unit tests there (this also compiles the Apple-framework code).
3. Follow the "first checks" lists in the phase reports with real EOS R6
   Mark II files.
4. Tune the culling thresholds and retouching strengths against real
   sessions; they are initial estimates.
5. Then decide which missing items matter most. Most of them need trained
   models, which need a Mac, real photographs and time.
