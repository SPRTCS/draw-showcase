# Draw

![Draw: a native whiteboard for iPhone, iPad and Mac that AI agents can draw on too. An iPad shows the Diagram from Text sheet with a generated flowchart; an iPhone shows a board with three frames.](assets/hero.png)

Draw is a native, hand-drawn whiteboard for iPhone, iPad and Mac. It turns a written description into a diagram with Apple's on-device model, and lets AI agents edit boards through a local MCP server, with every change visible and undoable.

[![App Store](https://img.shields.io/badge/App_Store-live-0D96F6?style=flat-square&logo=apple&logoColor=white)](https://apps.apple.com/us/app/draw-native-whiteboard/id6815704744)
![Platforms](https://img.shields.io/badge/platforms-iOS_·_iPadOS_·_macOS_26-111111?style=flat-square)
![Swift](https://img.shields.io/badge/Swift_6-SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white)
![Tests](https://img.shields.io/badge/tests-490_XCTest_cases-2EA44F?style=flat-square)
![MCP](https://img.shields.io/badge/MCP-Streamable_HTTP-6E56CF?style=flat-square)

## At a glance

<table>
<tr><td width="150"><strong>Status</strong></td><td>Live on the App Store for iPhone, iPad and Mac, version 1.2 (first release October 2026). Free.</td></tr>
<tr><td width="150"><strong>Role</strong></td><td>Designed and built by Arman Samary: product, rendering, input, agent interface, collaboration, release.</td></tr>
<tr><td width="150"><strong>Stack</strong></td><td>One SwiftUI multiplatform target, Swift 6. Core Graphics, Vision, FoundationModels, Network.framework, Multipeer Connectivity, GroupActivities, App Intents, Quick Look. No third-party packages.</td></tr>
<tr><td width="150"><strong>Size</strong></td><td>About 31k lines of Swift, plus 11k lines of tests with about 490 test cases (December 2026).</td></tr>
<tr><td width="150"><strong>Interesting for</strong></td><td>On-device LLM features that fail gracefully, MCP server design and agent safety, deterministic rendering, conflict-free collaboration.</td></tr>
</table>

## What it does

- **Sketch and organise.** Pens, highlighter, shapes, arrows that stay attached to shapes, sticky notes, images and SF Symbols, drawn with a deterministic hand-drawn look. Nine templates, from Kanban to SWOT.
- **Diagram from Text.** Describe a process and Draw drafts a flowchart or mind map with Apple Intelligence, entirely on the device. You see a live preview and the Mermaid text, edit either, then insert. Mermaid import and Auto Arrange work on any diagram.
- **Built for Apple Pencil.** Pressure-sensitive strokes, hold a stroke to snap it into a clean shape, and on-device handwriting-to-text with Vision.
- **Frames become slides.** Present frames as slides with a laser pointer. With a second display, the Mac (and iPhone or iPad with an external screen) shows a presenter view with speaker notes. Objects can link to frames.
- **AI agents as collaborators.** On the Mac, a local MCP server with 34 tools lets Claude Code, Codex or other clients read, draw, lay out and export boards. Draw itself ships no AI service and no account.
- **Part of the system.** `.draw` files in iCloud Drive, Quick Look thumbnails and PDF previews, Spotlight, Shortcuts and Siri, a share extension, and export to PNG, SVG, PDF, Excalidraw and HTML.
- **Collaboration (beta).** Nearby devices without internet, or SharePlay in FaceTime, with live cursors and laser pointers.

![Three real Draw screens: an iPad board with three frames used as slides, the iPhone properties sheet with stroke and fill colours, and the iPhone symbol picker.](assets/gallery.png)

## The hard parts

### 1. An on-device model that is allowed to be wrong

**Problem.** Apple's on-device model is small. Asked for a diagram, it invents arrow targets, uses labels where IDs belong, strings a mind map into one long chain and sometimes refuses or runs out of context. Users must never get a broken board, and the description must not leave the device.

**Decision.** Generation is guided: `@Generable` types with `@Guide` constraints mean the model can only answer with a diagram type, at most 24 nodes and a list of edges, sampled greedily. The draft then goes through a strict validator that repairs what is safe (labels used as IDs, a mind map that is a chain becomes a star, a node with labelled answers becomes a decision) and explains what is not, in a sentence the model can act on. Exactly one corrective retry follows, then a lenient pass that drops broken arrows. The output is Mermaid text, not shapes: the person sees a rendered preview and the text, can correct both, and the insert is one Undo step. Every model error maps to a message the person can act on (turn on Apple Intelligence, shorten the text, rephrase).

**Trade-off.** Mermaid as the hand-over limits diagrams to what the importer can express. In return, the AI step is reviewable and the same importer, layout and undo path serve both humans and the model. The model sits behind a protocol, so tests run the full pipeline, including the retry and every error mapping, without Apple Intelligence. See [`snippets/diagram-from-text.swift`](snippets/diagram-from-text.swift).

```swift
let response = try await session.respond(to: prompt, generating: GeneratedDiagram.self,
                                         options: GenerationOptions(samplingMode: .greedy))
// …
case .failure(let problem):   // e.g. "An arrow uses the id \"n7\", which is not the id of a node."
    let second = try await generator.draft(instructions: instructions,
                                           prompt: prompt(for: description, correcting: problem.reason))
```

### 2. Agents that work next to you, not behind your back

**Problem.** An agent that silently rewrites a board is a liability. The user needs to see what changed, by whom, and get it back.

**Decision.** Every MCP change runs through the same document and `UndoManager` as a user edit, as one step named "Agent: …". A violet pointer labelled with the client's name moves to each change and the changed objects glow; the view follows new content, but never while the user is dragging, zooming or typing. The agent's `undo` tool only undoes agent steps unless it passes `force`, and tools refuse to act while the user is mid-gesture. Locked objects are protected the same way. The other direction works too: the user can mark objects for the agent with a note, which the agent reads with `get_requests` and closes with `resolve_request`.

**Trade-off.** Agents get "try again in a moment" errors while the user is busy. That keeps the user in control of their own pointer. Tools are shaped for models: unknown keys come back as warnings with "did you mean" suggestions, large boards are paged, and `layout_diagram` and `add_mermaid` let an agent describe structure while Draw does the placement. See [`snippets/mcp-agent-guards.swift`](snippets/mcp-agent-guards.swift).

### 3. "Local" is not a security boundary

**Problem.** The MCP server binds to `127.0.0.1`, but any web page in the user's browser can still send requests to localhost, and DNS rebinding can point a foreign domain at it.

**Decision.** Every request must carry a loopback `Host` with the server's port, no foreign browser `Origin`, a JSON body (which rules out browser "simple" form posts) and, unless the user switches it off, a bearer token stored in the Keychain, compared in constant time. The protocol version is negotiated per session (2024-11-05 to 2025-11-25). Under the App Sandbox, file tools reach only the chosen boards folder (a security-scoped bookmark), Downloads and boards the app already knows, and exports never overwrite.

**Trade-off.** Clients need the token in their configuration. Draw generates ready-made config for Claude Code, Codex, Cursor and Claude Desktop, with the token hidden until revealed. The server exists only on the Mac, because iOS does not allow long-running servers; boards in iCloud Drive carry agent edits to iPhone and iPad.

### 4. The sketch is deterministic

**Problem.** Hand-drawn lines are random by nature. Re-rolled on every frame, shapes would shimmer while panning, exports would differ from the canvas, and two collaborators would see different drawings.

**Decision.** Every element carries a seed, and Draw ports the rough.js generator, including its Lehmer PRNG, to Swift. One geometry pipeline feeds the canvas, PNG, SVG, PDF (one page per frame), printing and the Quick Look extensions. While the pen is down, the live stroke lives on its own layer and is committed as one undo step when it lifts, so the document is not copied at pen-sample rate. Shape recognition ("hold to shape") is plain geometry: resampling, a closure test, Ramer-Douglas-Peucker corners and fit errors, so it answers while the pen is still down and works offline.

**Trade-off.** Porting rough.js means owning its quirks in Swift. See [`snippets/deterministic-rough-line.swift`](snippets/deterministic-rough-line.swift).

### 5. Collaboration that converges, also offline

**Problem.** Two people can edit one board nearby, over SharePlay, or each on their own copy offline, and the copies must merge when they meet again.

**Decision.** One merge model for all three: per-element last-writer-wins registers stamped by a hybrid logical clock. Content and z-order are separate registers, so a restyle and a reorder of the same object both survive; z-order uses fractional indices. Stamps, tombstones (kept 30 days) and indices are stored in the `.draw` file. Stamps more than five minutes ahead of the local clock are rejected, so one device with a wrong clock cannot win every conflict. SharePlay messages stay below 60 KB; large boards are chunked and images travel once, checksum-verified.

**Trade-off.** Last-writer-wins per element can drop one side of a concurrent edit to the same object. For a whiteboard that is acceptable, and a pre-merge snapshot can be restored. Collaboration is still labelled beta. See [`snippets/hybrid-clock-merge.swift`](snippets/hybrid-clock-merge.swift).

## Architecture

```mermaid
flowchart LR
    Agent["AI agent (Claude Code, Codex)"] -->|"HTTP JSON-RPC, token"| MCP["MCP server, 127.0.0.1, Mac only"]
    MCP -->|"Agent: … undo steps"| Editor["BoardEditor: tools, selection, undo, camera"]
    Input["Touch, Pencil, trackpad, keyboard"] --> Editor
    DFT["Diagram from Text (FoundationModels)"] -->|"Mermaid text, reviewed"| Mermaid["Mermaid import + auto layout"]
    Mermaid --> Editor
    Editor --> Doc["BoardDocument (.draw JSON)"]
    Doc --> iCloud["iCloud Drive"]
    Editor --> Render["ElementRenderer: rough.js port"]
    Render --> Export["PNG, SVG, PDF, print"]
    Render --> QL["Quick Look extensions"]
    Editor <--> Merge["SceneMerge: LWW + hybrid clock"]
    Merge <--> Peers["Multipeer, SharePlay"]
    Intents["App Intents, Spotlight, Share extension"] --> Doc
```

Module boundaries, data flow, failure modes and the security model are in [ARCHITECTURE.md](ARCHITECTURE.md).

## Quality

- **About 490 XCTest cases.** Unit tests on macOS cover the editor, MCP tools and agent flows (43 tests), Diagram from Text and Auto Arrange (23), merge and transports, rendering, the Mermaid parser, frames, ink and system integration.
- **15 XCUITests** walk through drawing, inserting, frames, export and the toolbar on iPhone and iPad simulators. A launch argument disables onboarding and animations, exposes canvas objects to accessibility, and can simulate Apple Intelligence states.
- **Release path:** `project.yml` (XcodeGen) is the source of truth; the generated project and shared scheme are committed. Xcode Cloud archives iOS and macOS on every push to `main` and delivers to internal TestFlight; App Store releases are a manual step.
- The App Store screenshots are real captures of the 1.2 build, including a diagram the on-device model actually generated.

## Limits and next steps

- Diagram from Text needs a device with Apple Intelligence. Other devices can still paste Mermaid.
- The MCP server runs only on the Mac. iPhone and iPad receive agent edits through iCloud Drive, not live.
- Nearby collaboration and SharePlay are in beta.
- Orthogonal arrow routing is simpler than Excalidraw's elbow router.

## In this repo

| File | Why it is worth reading |
|---|---|
| [`snippets/diagram-from-text.swift`](snippets/diagram-from-text.swift) | Guided generation, a validator that talks back to the model, one retry, and a reviewable hand-over. |
| [`snippets/mcp-agent-guards.swift`](snippets/mcp-agent-guards.swift) | Loopback hardening for a local HTTP MCP server, and the undo rules for agent edits. |
| [`snippets/hybrid-clock-merge.swift`](snippets/hybrid-clock-merge.swift) | Per-element LWW registers with a hybrid logical clock and clock-skew rejection. |
| [`snippets/deterministic-rough-line.swift`](snippets/deterministic-rough-line.swift) | A seeded rough.js port, so canvas, exports and peers draw the same wobble. |
| [`snippets/handwriting-vote.swift`](snippets/handwriting-vote.swift) | Making Vision read whiteboard handwriting by rendering variants and voting. |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Modules, rendering, agent boundary, collaboration and failure modes. |

---

The production source is private. I'm happy to walk through it or grant read-only access for interviews:
[armansamary@gmail.com](mailto:armansamary@gmail.com)

More work: [github.com/SPRTCS](https://github.com/SPRTCS)

The code excerpts in `snippets/` are MIT-licensed. Draw's name, icon, screenshots and the app itself are not. See [LICENSE](LICENSE). The renderer is a Swift port of [rough.js](https://github.com/rough-stuff/rough) (MIT), and the Excalidraw format support and alignment logic follow [Excalidraw](https://github.com/excalidraw/excalidraw) (MIT).
