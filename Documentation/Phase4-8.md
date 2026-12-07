# Phases 4–8 report

## How retouching works (Phases 4, 5, 6 and Magic Studio)

Retouching is part of each photograph's `EditSettings`, so it is
non-destructive, undoable, saved in the catalogue and applied on export.
All four workspaces edit the same settings as Develop.

There is **no custom-trained model**. The operations are classical image
processing, guided by Apple Vision's on-device face landmarks and
person/subject masks:

| Operation | Technique |
| --- | --- |
| Skin smoothing, wrinkle reduction | Frequency separation: mid-sized unevenness is removed; the broad shape and the finest texture (pores, weave) are kept |
| Blemish and dust removal | Morphological closing, which removes small dark spots |
| Flyaways, eyebrow strays, fine facial hair | Morphological opening and closing, which removes thin strands, applied only in a band outside the head outline, a ring around the brows, or on skin |
| Under-eye, shine, eyes, teeth, lips, skin tone | Local tone and colour adjustments inside regions built from face landmarks |
| Object removal, manual hair brush | Fill from the surroundings by normalised convolution at several scales |
| Background blur / removal / replacement, subject light | Apple Vision's subject mask |

## Verification status

| Part | Status |
| --- | --- |
| Retouch settings, brush strokes, face-region geometry | Compiled and tested on Linux: 6 tests |
| Presets, strength, built-ins, XMP import, reference matching | Compiled and tested: 9 tests |
| Claude tools, confirmation gate, request format, conversation loop, MCP protocol | Compiled and tested: 11 tests |
| Tools against the catalogue, approval queue | Compiled and tested: 4 tests |
| Tiling, model discovery | Compiled and tested: 4 tests |
| `rosina-mcp` executable | Built and run end to end on Linux |
| Retouch rendering (Core Image + Vision) | **Not compiled.** Syntax check only |
| Core ML model loader, Keychain | **Not compiled.** Syntax check only |
| All workspaces and the Claude panel | **Not compiled, never launched** |
| Any real photograph; a real Claude API call | **Not tested** |

Total: 94 unit tests, 0 failures.

The retouch rendering is the least certain code in the project. It chains
many Core Image filters in ways that could not be run even once, including
arithmetic between images that relies on Core Image keeping negative values.
Treat every retouching result as unproven until seen on real portraits.

## Not delivered

**Portrait AI:** acne is handled only as "small dark spots"; there is no
dedicated acne or mole detection, and blemish removal cannot tell a blemish
from a small mole. Retouching covers the face only, not neck or body skin.

**Hair AI:** hairline cleaning and hair-edge refinement are not built. There
is no hair segmentation model: the "hair" area is the band outside the
person's outline around the head. Flyaways that cross the face or lie inside
the hair are not detected. The intentional-versus-unwanted distinction is
purely positional.

**Fabric AI:** only wrinkle and fold reduction. Shirt and suit straightening,
collar correction, lapel alignment, tie straightening, sleeve correction,
trouser creases as shapes, clothing edge correction and fabric alignment are
**not built** — they need a model that understands garments. Clothing
detection is "the person, below the chin, minus skin-coloured areas".

**Magic Studio:** generative fill, image expansion and reflection removal are
**not built** — they need a generative model. Object removal is a smooth
fill, not content-aware synthesis: it will not rebuild texture or structure.
Enlargement is Lanczos resampling, not AI upscaling.

**Presets:** XMP import translates slider values; Adobe's rendering differs,
so imported looks are approximate, and absolute white balance, lens, masks
and profiles in XMP files are not translated. Camera profiles are presets you
assign to a camera model, applied on request (not automatically at import).

**AI engine:** no models were trained, and there is no Python/PyTorch
training code, no ONNX Runtime, and no model update mechanism beyond picking
the newest version found in the Models folder. The model manager can load a
Core ML model but no feature uses one yet.

**Claude:** cannot see photographs (by design in this version), so requests
like "make these look like a luxury fashion editorial" are answered from
metadata and statistics, not from looking at the images.

## First checks on a Mac

1. Build; fix compiler errors; run `./Scripts/test.sh`.
2. Portrait AI on a real portrait: turn on "Show Detected Skin" and confirm
   the overlay covers skin and not eyes, brows or lips. Then try each slider.
3. Hair AI: "Show Flyaway Area", then raise Flyaway Removal slowly and watch
   the hair outline for damage.
4. Fabric AI on a creased shirt; check buttons and stitching survive.
5. Magic Studio: remove a small object on a plain background.
6. Presets: apply a built-in preset at 50% and 100%; import one XMP.
7. Claude: add a key, ask for the best 10, approve one rating change, undo an
   edit it made.
