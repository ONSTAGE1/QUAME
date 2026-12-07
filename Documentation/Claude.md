# Claude integration

Claude is optional. Rosina is fully functional without a key and offline.

## What Claude can and cannot do

Claude works only through the tools below. There is no tool that deletes,
moves, renames or overwrites a photograph, and none that exports on its own.

| Tool | Kind | Purpose |
| --- | --- | --- |
| `get_session_info`, `list_photos`, `get_photo_metadata` | Read | Session, photographs, metadata, edits, culling scores |
| `get_image_statistics` | Read | Tone and colour numbers measured on the Mac |
| `find_photos_with_issue`, `get_culling_recommendations` | Read | Closed eyes, soft frames, best N, best of bursts |
| `list_adjustments`, `list_presets` | Read | What can be adjusted; available presets |
| `select_photos`, `prepare_export` | Interface | Select photographs; fill in the export form (you press Export) |
| `apply_adjustments`, `apply_preset`, `apply_retouching` | **Needs approval** | Non-destructive edits, each one undoable history step |
| `create_preset`, `set_rating`, `set_culling_category` | **Needs approval** | Save a preset; rate; categorise (rejecting only labels) |

**Privacy.** Claude receives your messages, file names, camera and exposure
metadata, ratings, edit settings and Rosina's analysis numbers. It never
receives a photograph: this version has no code that uploads an image, so
Claude cannot see pictures and is told to say so.

**Model.** Requests go to `claude-opus-5-5` over HTTPS with URLSession
(there is no official Anthropic SDK for Swift).

## External Claude clients (MCP)

`rosina-mcp` is a Model Context Protocol server over standard input/output.
Build it:

```bash
swift build -c release --package-path Packages/RosinaKit --product rosina-mcp
```

The binary is at `Packages/RosinaKit/.build/release/rosina-mcp`. Register that
path as a stdio MCP server in your Claude client. With Claude Code:

```bash
claude mcp add rosina /full/path/to/rosina-mcp
```

Read tools answer straight from the catalogue. Anything that would change
Rosina is **queued, not applied**: it appears in Rosina's Claude panel under
"Requests from an external Claude", where you approve or decline it.

## Verification

Compiled and tested on Linux: the tool catalogue, the confirmation gate, the
request format, the conversation loop (against a scripted fake server), the
MCP protocol, every tool against a real catalogue, and the approval queue.
`rosina-mcp` was built and exercised end to end on Linux.

Not verified: a real request to Anthropic's API (no key was available), the
Keychain code, and the Claude panel interface.
