# Rosina

Professional photography editing, RAW development and AI retouching for macOS.
*Your Vision. Your Workflow. Your Edit.*

All eight phases are written. **The application has never been compiled or
launched on a Mac**: it was built in a Linux environment with no macOS, Xcode
or Apple frameworks. The logic underneath the interface is compiled and
unit-tested (94 tests); everything that touches Apple frameworks, and the
whole interface, has only passed a syntax check. Read
[Documentation/Status.md](Documentation/Status.md) first: it says exactly what
is verified, what is not, and what from the brief is not built.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode 16 or later

## Build and run

```bash
open Rosina.xcodeproj
```

Select the **Rosina** scheme and press Run (⌘R). Or from Terminal:

```bash
xcodebuild -project Rosina.xcodeproj -scheme Rosina -configuration Debug build
```

If Xcode will not open the project file, regenerate it from `project.yml`:

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

## Run the tests

```bash
./Scripts/test.sh
```

## What Phase 1 contains

| Area | What works |
| --- | --- |
| Interface | Neutral grey interface in the style of classic professional photo editors: module picker across the top, collapsible left and right panels with triangle headers, histogram, single-line sliders with colour tracks, numbered grid cells, filmstrip with an information bar |
| Import | Files, folders and whole sessions (recursive) via ⇧⌘I, the Import button, or drag and drop; progress and cancel; re-import never duplicates |
| File detection | By file content, not just extension: Canon CR3, JPEG, CR2, NEF, ARW, RAF, DNG, TIFF, PNG, HEIF, PSD |
| Catalogue | SQLite at `~/Library/Application Support/Rosina/Catalogue.sqlite`; persists between launches; stores a reference to each original |
| Metadata | Camera, lens, ISO, aperture, shutter, focal length, capture date, dimensions (via ImageIO) |
| Thumbnails | Generated in the background, cached on disk in Application Support, rebuilt on demand |
| Browser | Adjustable grid; loupe with full-resolution decode, pinch / ⌘= / ⌘− zoom, drag to pan, double-click for fit ↔ 100% |
| Ratings and labels | 0–5 stars and five colour labels, on one or many photographs, saved immediately |
| Search and filter | Text search (name, folder, camera, lens); minimum rating, colour label, RAW / non-RAW, camera, folder; five sort orders |
| Settings | Catalogue location, thumbnail cache size and clear, module status |

## What Phase 2 adds

| Area | What it does |
| --- | --- |
| Develop | Exposure, contrast, highlights, shadows, whites, blacks, temperature, tint, vibrance, saturation; every control has a slider, numeric field and reset |
| Colour | Profiles, tone curves (RGB and per channel), HSL (8 bands), RGB mixer, colour grading (shadows / midtones / highlights), calibration |
| Detail | Sharpening, noise reduction, texture, clarity, dehaze (simplified), grain |
| Optics and geometry | Vignetting; crop tool with Free, Original, 1:1, 4:5, 5:7, 16:9 and custom ratios; straighten; rotate; flip; vertical and horizontal perspective |
| Masks | Linear gradient, radial gradient, luminance range, colour range, subject, background, people; each with its own local adjustments and overlay |
| History | Every change is a step; undo, redo, or click any step to return to it; saved with the photograph |
| Storage | Edits are saved in the catalogue as settings, never baked into the original |
| Export | JPEG, TIFF, PNG; quality; 8/16-bit; long-edge resize; DPI; sRGB, Adobe RGB, ProPhoto RGB; text watermark; naming templates; presets; batch with progress and cancel |

## What Phase 3 adds

| Area | What it does |
| --- | --- |
| Analysis | Runs automatically after import (or on demand), on this Mac only: sharpness, motion blur, exposure and clipping, faces, eye openness, main subject, look-alike hash |
| Grouping | Bursts (by capture time) and similar frames (by time and appearance); the strongest frame of each group is identified |
| Scoring | A 0–100 quality score from sharpness, expression, composition and exposure, with adjustable importance for each |
| Categories | Rosina Select, Excellent, Review, Duplicates, Reject |
| Recommendations | Best 30 / 50 / 100, everything above a chosen score, best of every burst |
| Decisions | Accept, or move any photograph to any category; your decision always overrides the recommendation and is saved. Nothing is ever deleted |

## What Phases 4–8 add

| Area | What it does |
| --- | --- |
| Portrait AI | Skin smoothing that keeps pores, blemish removal, under-eye, shine, eyes, teeth, lips, skin tone, facial detail; every face in the frame; batch |
| Hair AI | Flyaway removal around the head outline, eyebrow strays, fine facial hair, assisted and manual removal brushes, area overlay, before/after slider |
| Fabric AI | Wrinkle and fold reduction that keeps weave and stitching; automatic clothing area or painted areas |
| Magic Studio | Object removal brush, dust removal, background removal, replacement (colour or image) and blur, subject light, 2× enlargement on export |
| Presets | 16 built-in presets in 8 categories, strength, live previews, save, import XMP, import/export Rosina presets, camera profiles, batch apply, reference matching |
| Claude | Optional panel; 16 approved tools; every change needs your approval; key in Keychain; MCP server for external Claude clients |
| AI model manager | Tiled processing, model discovery and versions, Core ML loading, system report in Settings |

Portrait, Hair, Fabric and Magic Studio use classical image processing guided
by Apple's on-device face and person detection. No custom-trained or
generative model is included; see Status.md for what that rules out.

Originals are only ever opened for reading. "Remove from Catalogue" removes
the catalogue entry and its cached thumbnail, never the file.

### Keyboard shortcuts

| Key | Action |
| --- | --- |
| ⇧⌘I | Import |
| ← → ↑ ↓ | Move between photographs |
| Space / Return | Open loupe, or return to grid |
| G / E | Grid / loupe |
| 0–5 | Set rating |
| 6 7 8 9 | Red, yellow, green, blue label |
| ⌘= ⌘− ⌘0 ⌥⌘1 | Zoom in, out, fit, 100% |
| ⌘Z / ⇧⌘Z | Undo / redo edit (Develop) |
| Tab | Hide / show both side panels |
| F7 / F8 / F6 | Hide / show left panel, right panel, filmstrip |
| Double-click a slider's name | Reset that adjustment |
| \\ | Before / after (Develop) |
| R | Crop tool (Develop); Return closes it |
| ← → | Previous / next photograph (Develop) |
| P / X / U | Pick / reject / unflag (Library); select / reject / use recommendation (Culling) |
| C / N | Compare / survey selected photographs (Library) |
| ⌘' | Create virtual copy |
| ⇧⌘C / ⇧⌘V / ⇧⌘S | Copy / paste / sync settings |
| ⌘Z / ⇧⌘Z | Also undo / redo in Portrait, Hair, Fabric, Magic Studio, Presets |
| ⌃⌘F | Full screen |

## Project structure

```
Rosina.xcodeproj            Xcode project (app target)
project.yml                XcodeGen spec for the same project
Rosina/                     App target
  Application/             App entry point, workspaces, storage paths
  Interface/               Root window, module picker, settings
    Library/               Library workspace views and view model
    Develop/               Develop workspace: sliders, curve, crop, masks, history
    Export/                Export workspace
    Culling/               Assisted Culling workspace
    Retouch/               Portrait, Hair, Fabric and Magic Studio workspaces
    Presets/               Presets workspace
    Claude/                Claude panel
    Shared/                Theme, rating and label controls, keyboard
Packages/RosinaKit/         Non-UI modules (Swift package)
  Sources/RosinaCatalogue/  Catalogue Database (SQLite)
  Sources/RosinaLibrary/    File detection, import, metadata, thumbnails
  Sources/RosinaDevelop/    Edit model, colour maths, curves, geometry, masks, history
  Sources/RosinaRender/     RAW decoding and Core Image rendering pipeline
  Sources/RosinaExport/     Naming templates, overwrite safety, file writer
  Sources/RosinaCulling/    Image analysis, scoring, grouping, categories, recommendations
  Sources/RosinaPresets/    Presets, built-in looks, XMP import, reference matching
  Sources/RosinaClaude/     Approved tools, confirmation gate, API client, MCP protocol
  Sources/RosinaAssistant/  Connects Claude's tools to the catalogue
  Sources/RosinaAIModels/   Tiling, model discovery, Core ML loading
  Sources/rosina-mcp/       MCP server executable
  Sources/RosinaModules/    Registry of every module and its phase
  Tests/                   Unit tests
Documentation/             Phase reports
Scripts/                   Helper scripts
```

## Organising (Library)

| Feature | How |
| --- | --- |
| Pick / reject flags | P, X, U; flag buttons under the grid; filter by flag. Rejecting only marks a photograph |
| Keywords | Right panel › Keywording (comma-separated, applies to the selection); Keyword List filters by keyword; keywords are searchable |
| Title & caption | Right panel › Title & Caption; searchable |
| Collections | Left panel › Collections › + ; right-click a photograph › Add to Collection. Photographs are never moved |
| Smart collections | Left panel › Collections › + › New Smart Collection: rules on rating, flag, label, keyword, file name, folder, camera, lens, title, RAW, edited, capture date; match all or any |
| Virtual copies | ⌘' or right-click › Create Virtual Copy: a second catalogue entry with its own edit; no file is copied |
| Compare / survey | C compares two selected photographs; N surveys all selected |
| Import | Add in place, or copy from a card into a folder organised by date, optionally renamed, with keywords; suspected duplicates skipped |
| Copy / paste / sync settings | ⇧⌘C choose parts to copy, ⇧⌘V paste onto the selection, ⇧⌘S sync from the focused photograph |
| Snapshots | Develop › left panel › Snapshots › + ; click one to return to it |

## Develop tools

| Tool | How |
| --- | --- |
| Spot removal | Q or the bandage icon under the histogram. Click a spot to remove it; drag the dashed circle to pick the source. Heal blends the surrounding tone, clone copies exactly. Delete removes the selected spot |
| Brush masks | Masks › Add Mask › Brush, then Paint or Erase. Strokes are stored on the uncropped photograph |
| Lens corrections | Distortion, red/cyan and blue/yellow fringe, lens vignetting. Manual only: Rosina has no lens-profile database |

## Output modules

All output modules use the selected photographs, or every photograph in view when fewer than two are selected, rendered with their edits.

| Module | What it does |
| --- | --- |
| Map | Shows photographs with a GPS location (read from the camera on import) on a map; place selected photographs by clicking the map, or remove their location |
| Book | Page designs (one photo, full page, two across, two stacked, four, photo with caption), auto layout, per-page design, optional title page; saves a print-ready PDF at 300 ppi for any book printer |
| Slideshow | Timing, cross-fade, shuffle, repeat, captions; plays with edits applied. Esc or a click stops |
| Print | Paper sizes, orientation, rows and columns, margins, spacing, fit or fill, captions, repeat one photo per page; prints through the macOS print dialog or saves a PDF |
| Web | A self-contained gallery folder (index.html, large images, thumbnails) with no scripts or tracking; open it locally or upload it to any web host |

## Plugins

Settings › Plugins switches each plugin on or off.

| Plugin | What it does |
| --- | --- |
| Claude | Optional assistant (see below). Uses the internet; needs an Anthropic API key |
| Edit In | Sends a rendered copy of the selected photographs (TIFF 16-bit by default) to any Mac app you add, such as a retouching app. The copy goes to Pictures › Rosina Edits and into the catalogue; when you return to Rosina, changes the other app saved are picked up. Photo › Edit In, ⌥⌘E, or right-click › Edit In |
| Pixieset | Delivery collections, one per client gallery. Add finished photographs, then Export › Deliver to Pixieset prepares the new and edited ones as sRGB JPEGs in Pictures › Rosina Deliveries, shows the folder and opens the collection in Pixieset for you to drag them in. Rosina does not sign in to Pixieset or upload by itself |

## Using Claude

Open the Claude panel from the top bar and add an Anthropic API key (stored in
the Keychain). Claude receives text, metadata and Rosina's analysis numbers,
never photographs. See [Documentation/Claude.md](Documentation/Claude.md) for
the tool list and for connecting an external Claude client through MCP.

See [Documentation/Status.md](Documentation/Status.md) for the overall state, and
the per-phase reports ([1](Documentation/Phase1.md), [2](Documentation/Phase2.md),
[3](Documentation/Phase3.md), [4–8](Documentation/Phase4-8.md)) for test results,
limitations and the next milestone.
