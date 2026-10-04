# Draw architecture notes

This document describes the boundaries that matter most in the production app. It intentionally omits signing identities, App Store Connect identifiers, team IDs and other operational details.

## 1. One multiplatform target

Draw is a single SwiftUI app target for iOS and macOS. Platform differences are pushed to the edges:

- `CanvasInput_iOS` / `CanvasInput_macOS` translate touches, Pencil, hover, trackpad and keyboard into the same editor commands;
- the toolbar adapts from a lettered top bar (Mac, iPad) to a compact bottom bar with grouped tool slots (iPhone);
- everything below the input layer — model, editor, rendering, merge, export — is shared.

```text
Sources/
├── Model/          Elements, scene, geometry, arrow bindings, frames, spatial index, rich text
├── Rendering/      Rough generator, ElementRenderer, PNG/SVG/PDF exporters, handwriting rasteriser
├── Document/       BoardDocument (ReferenceFileDocument + undo), registry, Excalidraw + Mermaid import
├── Editor/         BoardEditor (+Text, +Camera, +Frames, +Ink, +Agent, +Flowchart), tools, preferences
├── Views/          Canvas, toolbars, style panel, export, presentation, palettes
├── MCP/            HTTP server, tools, validation, layout, settings (macOS only)
├── Collaboration/  Session, SceneMerge, Multipeer and SharePlay transports
├── Intents/        App Intents, BoardEntity, Spotlight, share-inbox import
└── Shared/         App Group inbox shared with the Share extension
Extensions/         Quick Look thumbnail + preview, Share extension (iOS and macOS)
```

## 2. Document model

A board is a `.draw` file: JSON closely modelled on the Excalidraw scene format, opened through `DocumentGroup` so iCloud Drive, autosave, versions and the Files app work natively.

- Elements carry a stable ID, a rendering seed and a version stamp.
- Arrows store bindings to the shapes they connect; moving a shape re-routes its arrows.
- Frames own children; moving a frame moves its content and rendering clips to the frame.
- Merge metadata (edit stamps, tombstones, fractional z-indices, slide order) lives in the file, so merging works across sessions and after offline edits.
- Excalidraw import/export converts bound text containers into native labels and back.

## 3. Rendering pipeline

```mermaid
flowchart LR
    E["Element + seed"] --> G["RoughGenerator<br/>deterministic geometry"]
    G --> C["SwiftUI Canvas<br/>culled via spatial index"]
    G --> P["PNG / print"]
    G --> S["SVG (vector)"]
    G --> D["PDF (vector, page per frame)"]
    G --> Q["Quick Look<br/>thumbnail + PDF preview"]
```

`ElementRenderer` produces geometry once per element and seed; the canvas, all exporters and the Quick Look extensions consume the same output. `renderBounds` accounts for stroke width, sketch wobble, arrowheads, pressure-widened ink and glyph overhang, so exports are never clipped and culling never drops a visible edge.

The live pen stroke is drawn on its own layer and committed to the document only when the pointer lifts (see README §2).

## 4. Agent boundary (MCP)

```mermaid
sequenceDiagram
    participant Agent as AI agent
    participant Server as MCP server (127.0.0.1)
    participant Tools as MCPTools
    participant Editor as BoardEditor
    participant User as User's window

    Agent->>Server: POST /mcp (Bearer token, JSON-RPC)
    Server->>Server: Host + Origin + Content-Type + protocol version checks
    Server->>Tools: tools/call add_elements
    Tools->>Tools: Validate keys, suggest fixes, resolve board by ID / path / name
    Tools->>Editor: Apply as one undoable agent change
    Editor->>User: Violet agent cursor + highlight, scroll if off-screen
    Tools-->>Agent: Result + warnings
    User-->>Server: Later edits
    Server-->>Agent: notifications/resources/updated (SSE, batched ~0.5 s)
```

- **Transport:** Streamable HTTP with SSE on Network.framework; protocol versions 2024-11-05 through 2025-11-25 are negotiated per session.
- **Surface:** about 33 tools (read, find, add, update, layout, Mermaid, frames, align/distribute, export, screenshot, undo/redo, files, agent requests), `draw://board/<id>` resources with subscriptions, and task prompts.
- **Safety:** loopback bind, Host/Origin validation, JSON-only bodies, Keychain bearer token, sandbox-bounded file paths, locked objects and user changes protected unless the agent passes `force`.

## 5. Collaboration

Two transports share one protocol:

| | Nearby | SharePlay |
|---|---|---|
| Discovery | Multipeer Connectivity, four-digit confirmation code | FaceTime / Messages via GroupActivities |
| Board data | Reliable `MCSession` messages | `GroupSessionMessenger` (reliable) |
| Cursors, laser | Unreliable `MCSession` messages | `GroupSessionMessenger` (unreliable) |
| Images | `MCSession` resources, hash-verified | `GroupSessionJournal` |

On connect, each editing device sends its full state and both boards merge; afterwards only deltas flow (at most every 80 ms). Messages stay below 60 KB; large states are split by element and single huge elements into numbered parts. Viewers in “watch only” mode never write back.

`SceneMerge` keeps per-element last-writer-wins registers with hybrid-logical-clock stamps. Board settings, slide order and agent requests are separate registers, so unrelated concurrent changes never overwrite each other. A pre-merge snapshot can be restored.

## 6. System integration

- **Quick Look:** thumbnail and vector PDF preview extensions reuse the renderer without the editor; embedded images are decoded downscaled.
- **App Intents:** create, open, add note, add image and export actions with German and English phrases; boards are exposed as `BoardEntity` from a bookmark-backed list of known boards.
- **Spotlight:** open boards are indexed with title, thumbnail and text a few seconds after the last change; deleted files are pruned on launch.
- **Share extension:** text, links and up to ten images go into an App Group inbox; the app imports them when active and deletes an entry only after it is on a board.

## 7. Quality and release

- macOS unit tests cover the editor, MCP tools and agent flows, merge, rendering fixes, Mermaid parsing, frames, ink and system integration.
- iOS UI tests walk through the main flows on iPhone and iPad simulators with screenshots in the result bundle; a launch argument disables onboarding and animations and exposes canvas objects to accessibility.
- `project.yml` (XcodeGen) is the source of truth; the generated project and shared schemes are committed so Xcode Cloud can archive iOS and macOS on every push to `main` and distribute to internal TestFlight.
