# Draw architecture

How the production app is divided, how data moves, what happens when things fail, and where the trust boundaries are. Signing identities, store identifiers and other operational details are left out on purpose.

## 1. One multiplatform target

Draw is a single SwiftUI app target for iOS and macOS. Platform differences are pushed to the edges:

- `CanvasInput_iOS` / `CanvasInput_macOS` translate touches, Pencil, hover, trackpad and keyboard into the same editor commands;
- the toolbar adapts from a lettered top bar (Mac, iPad) to a compact bottom bar with grouped tool slots (iPhone);
- everything below the input layer (model, editor, rendering, merge, export) is shared.

```text
Sources/
├── Model/          Elements, scene, geometry, arrow bindings, frames, spatial index, rich text
├── Rendering/      Rough generator, ElementRenderer, PNG/SVG/PDF exporters, handwriting rasteriser
├── Document/       BoardDocument (ReferenceFileDocument + undo), registry, Excalidraw + Mermaid import,
│                   Diagram from Text, diagram layout and Auto Arrange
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

The live pen stroke is drawn on its own layer and committed to the document as one undo step when the pointer lifts.

## 4. Diagram from Text (on-device model)

```
description ─▶ LanguageModelSession (guided: GeneratedDiagram) ─▶ DiagramDraft
            ─▶ strict check ─┬─ ok ──────────────────────────────▶ Mermaid text ─▶ preview + editable text ─▶ Insert (one undo step)
                             └─ problem ─▶ one corrective prompt ─▶ lenient check ─┘
```

- The model is `SystemLanguageModel.default` from FoundationModels. Availability is checked first and mapped to four states (available, unsupported device, Apple Intelligence off, model still preparing), each with its own message.
- The draft never touches the board directly. It becomes Mermaid flowchart text, which the existing `MermaidParser`, layout and import turn into shapes and bound arrows. The person reviews both the rendered preview and the text before inserting.
- `DiagramGenerating` is a protocol; tests and UI tests substitute a stand-in, so the pipeline, the retry and the error mapping are covered without Apple Intelligence.

## 5. Agent boundary (MCP, macOS only)

```mermaid
sequenceDiagram
    participant Agent as AI agent
    participant Server as MCP server (127.0.0.1)
    participant Tools as MCPTools
    participant Editor as BoardEditor
    participant User as User's window
    Agent->>Server: POST /mcp (Bearer token, JSON-RPC)
    Server->>Server: Host, Origin, Content-Type, token, protocol version
    Server->>Tools: tools/call add_elements
    Tools->>Tools: Validate keys, warn with suggestions, resolve board by ID, path or name
    Tools->>Editor: One undoable step named "Agent: …"
    Editor->>User: Labelled agent pointer, highlight, reveal if off-screen
    Tools-->>Agent: Result + warnings
    Server-->>Agent: notifications/resources/updated (SSE, batched)
```

- **Transport:** Streamable HTTP with SSE on Network.framework, protocol versions 2024-11-05 to 2025-11-25 negotiated per session.
- **Surface:** 34 tools (read, find, add, update, layout, Mermaid, frames, align and distribute, arrange, export, window screenshot, undo and redo, files, agent requests), `draw://board/<id>` resources with subscriptions, and task prompts. Limits: 2,000 elements per call, paged `get_board`.
- **Rules:** agent changes use action names that start with "Agent"; the `undo`/`redo` tools refuse user steps without `force`; tools that move the user's view or selection refuse while the user is mid-gesture; locked elements are skipped unless `force`.

## 6. Collaboration

Two transports share one protocol:

| | Nearby | SharePlay |
|---|---|---|
| Discovery | Multipeer Connectivity, four-digit confirmation code | FaceTime / Messages via GroupActivities |
| Board data | Reliable `MCSession` messages | `GroupSessionMessenger` (reliable) |
| Cursors, laser | Unreliable `MCSession` messages | `GroupSessionMessenger` (unreliable) |
| Images | `MCSession` resources, hash-verified | `GroupSessionJournal` |

On connect, each editing device sends its full state and both boards merge; afterwards only deltas flow (at most every 80 ms). Messages stay below 60 KB; large states are split by element and single huge elements into numbered parts. Viewers in “watch only” mode never write back.

`SceneMerge` keeps per-element last-writer-wins registers with hybrid-logical-clock stamps. Board settings, slide order and agent requests are separate registers, so unrelated concurrent changes never overwrite each other. A pre-merge snapshot can be restored.

## 7. System integration

- **Quick Look:** thumbnail and vector PDF preview extensions reuse the renderer without the editor; embedded images are decoded downscaled.
- **App Intents:** create, open, add note, add image and export actions with German and English phrases; boards are exposed as `BoardEntity` from a bookmark-backed list of known boards.
- **Spotlight:** open boards are indexed with title, thumbnail and text a few seconds after the last change; deleted files are pruned on launch.
- **Share extension:** text, links and up to ten images go into an App Group inbox; the app imports them when active and deletes an entry only after it is on a board.

## 8. Failure modes

| Failure | Behaviour |
|---|---|
| Apple Intelligence unavailable, off or still downloading | The sheet explains which, and Mermaid paste still works. |
| Model refuses, the description is too long or in an unsupported language | Mapped to a specific message; nothing is inserted. |
| Model returns an unusable draft | One corrective retry with the reason; then a lenient pass or a clear error. |
| Agent edits while the user drags or types | The tool returns "try again in a moment"; the user's gesture is never interrupted. |
| Agent tries to undo the user's work | Refused unless `force: true`. |
| Browser page or rebound domain calls the server | Rejected by the Host or Origin check (403) before any tool runs. |
| Shortcut writes to a board that is not open | Coordinated file access (`NSFileCoordinator`), so iCloud never sees a half-written file. |
| Share extension runs while Draw is closed | Items wait in the App Group inbox and are deleted only after they are on a board. |
| Peer with a wrong clock | Stamps more than five minutes ahead are ignored. |
| Merge result is unwanted | The pre-merge state can be restored locally. |

## 9. Security model

- The MCP server listens only on loopback, is on by default on the Mac, and requires a bearer token on new installs. The token lives in the Keychain and is compared in constant time.
- Requests must name a loopback host with the server's port, may not carry a foreign browser `Origin`, and must have a JSON body.
- Under the App Sandbox, file tools reach only the chosen boards folder (security-scoped bookmark), Downloads and boards the app already knows. Exports never overwrite.
- Draw ships no AI service and sends nothing to a server. Diagram from Text and handwriting recognition run on the device.

## 10. Quality and release

- macOS unit tests cover the editor, MCP tools and agent flows, Diagram from Text and Auto Arrange, merge and transports, rendering, Mermaid parsing, frames, ink and system integration.
- iOS UI tests run the main flows on iPhone and iPad simulators. A launch argument disables onboarding and animations, exposes canvas objects to accessibility and can simulate model availability.
- `project.yml` (XcodeGen) is the source of truth; the generated project and shared scheme are committed, so Xcode Cloud archives iOS and macOS on every push to `main` and delivers to internal TestFlight.
