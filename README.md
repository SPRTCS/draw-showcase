<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/app-icon-dark.png">
    <img src="assets/app-icon.png" width="144" alt="Draw app icon">
  </picture>
</p>

# Draw

> A native, hand-drawn whiteboard for iPhone, iPad and Mac — with a built-in MCP server, so AI agents can read, sketch and rearrange your boards right next to you.

**Platforms:** iPhone · iPad · macOS · Quick Look · Share extension · App Intents<br>
**Status:** Internal TestFlight beta on iOS and macOS, built and distributed with Xcode Cloud.

This is a public showcase repository. The production source code remains private; the architecture notes and selected excerpts here are published for portfolio review.

![Draw in one picture: an AI agent edits boards on the Mac over MCP, boards sync to iPhone and iPad, strokes become shapes and handwriting becomes text](assets/hero.svg)

<sub>Illustration drawn with rough.js — the same algorithm Draw ports to Swift for its sketchy look.</sub>

---

## What it does

Draw is an Excalidraw-style whiteboard built as **one native SwiftUI app** instead of a web canvas in a wrapper. It feels at home with a trackpad, a keyboard, a finger or an Apple Pencil, and it treats AI agents as first-class collaborators.

- **Hand-drawn diagrams** — rectangles, diamonds, ellipses, arrows, lines, pen, highlighter, text, sticky notes, images and SF Symbols, rendered with a deterministic sketchy look (three roughness levels, hachure, cross-hatch, solid fills)
- **Arrows that stay attached** — arrows dock to shapes and follow them; ⌘+arrow key, Tab or the “+” handles grow flowcharts and mind maps in seconds
- **Hold to shape** — draw a rough box, keep the pen still, and it becomes a clean rectangle while your finger is still down
- **Handwriting → text** — selected strokes are read on device with Apple Vision (German and English)
- **Frames and presentations** — named frames clip their content and double as slides, with a laser pointer and a slide organiser
- **Mermaid import** — paste a `flowchart` and get an auto-laid-out, editable diagram
- **Agents as co-pilots** — Claude Code, Codex or Claude Desktop connect to the Mac app over MCP; their edits appear live with a named cursor and stay undoable with ⌘Z
- **Collaboration (beta)** — nearby devices without internet, or SharePlay in FaceTime and Messages, with live cursors and laser pointers
- **Everywhere in the system** — iCloud Drive documents, Quick Look thumbnails and PDF previews, Spotlight, Shortcuts and Siri, “Send to Draw” from any share sheet
- **Export** — PNG, vector SVG and PDF (one page per frame), Excalidraw JSON, HTML and printing

---

## Why I built it

Whiteboards are where I think. Excalidraw nailed the feeling of a sketch that is good enough to share but never pretends to be finished — yet on Apple devices it lives in a browser tab: no Apple Pencil pressure, no Quick Look, no Shortcuts, no system share sheet, no real document model.

At the same time, AI agents became genuinely good at structure — turning a description into a flowchart, tidying a messy board, explaining an architecture — but they had nowhere native to draw.

So the goals for Draw were:

- **native first** — one SwiftUI codebase that behaves like a Mac app on the Mac and like an iPad app with a Pencil;
- **the sketch stays a sketch** — deterministic, hand-drawn rendering that looks identical in the canvas, in exports and on every collaborator's screen;
- **agents work *with* you, not instead of you** — every agent edit is visible, attributable and undoable;
- **local by default** — the MCP server never leaves `127.0.0.1`, recognition runs on device, collaboration works without internet;
- **open formats** — boards are JSON close to the Excalidraw format and round-trip to Excalidraw.

---

## Architecture

```mermaid
flowchart TB
    subgraph Agents["AI agents"]
        CC["Claude Code · Codex · Claude Desktop"]
    end

    subgraph Mac["Draw for Mac"]
        MCP["MCP server<br/>Streamable HTTP · 127.0.0.1 only<br/>bearer token in Keychain"]
        Tools["~33 tools · resources · prompts<br/>validation + did-you-mean warnings"]
        Registry["Board registry<br/>open boards with stable IDs"]
    end

    subgraph Core["Shared SwiftUI core (iOS + macOS)"]
        Editor["BoardEditor<br/>tools · selection · undo · camera"]
        Model["Scene model<br/>elements · frames · bindings · spatial index"]
        Render["ElementRenderer<br/>rough.js port · one geometry for canvas, PNG, SVG, PDF"]
        Recognize["Shape recognizer · Vision handwriting"]
    end

    subgraph Sync["Sharing and collaboration"]
        Doc[".draw documents<br/>DocumentGroup · iCloud Drive"]
        Merge["SceneMerge<br/>per-element LWW · hybrid logical clock"]
        Peer["Multipeer (nearby) · SharePlay"]
    end

    subgraph System["System integration"]
        QL["Quick Look thumbnail + PDF preview"]
        Intents["App Intents · Siri · Spotlight"]
        Share["Share extension → App Group inbox"]
    end

    CC -->|JSON-RPC| MCP --> Tools --> Registry --> Editor
    Editor --> Model --> Render
    Recognize --> Editor
    Editor <--> Doc
    Editor <--> Merge <--> Peer
    Render --> QL
    Intents --> Doc
    Share --> Editor
```

The MCP server only exists on the Mac, because iOS does not allow long-running servers. Agents therefore work through the Mac, and boards saved in iCloud Drive appear on iPhone and iPad automatically.

See [ARCHITECTURE.md](ARCHITECTURE.md) for the rendering, input, merge, agent and system-integration boundaries.

---

## Tech stack

| Layer | Technology |
|---|---|
| App | SwiftUI multiplatform (iOS 26 / macOS 26), Swift 6 strict concurrency, AppKit/UIKit input bridges |
| Documents | `ReferenceFileDocument` + `DocumentGroup`, Excalidraw-compatible JSON, iCloud Drive, security-scoped bookmarks |
| Rendering | Swift port of rough.js, Core Graphics renderer shared by canvas, PNG, SVG, PDF, printing and Quick Look |
| Input | Apple Pencil pressure, coalesced + predicted touches, hover preview, double-tap / squeeze, trackpad pinch |
| Recognition | Geometric shape recogniser, Vision `RecognizeTextRequest` (on device) |
| Agents | Embedded MCP server on Network.framework: Streamable HTTP, SSE, resource subscriptions, prompts |
| Collaboration | Multipeer Connectivity, GroupActivities (SharePlay), `GroupSessionJournal` for images |
| System | App Intents, Spotlight (Core Spotlight), Quick Look extensions, Share extension, App Groups |
| Localisation | String Catalogs, German and English |
| Testing | XCTest (editor, MCP, merge, rendering, parser) and XCUITest on iPhone and iPad simulators |
| Build and release | XcodeGen, Xcode Cloud, TestFlight, App Sandbox |

The private repository contains roughly **25k lines of first-party Swift** for the app and its extensions, plus **8.4k lines of tests** (about **370 test cases**).

---

## Selected engineering decisions

### 1. The sketch is deterministic

Rough, hand-drawn lines are random by nature. If that randomness were re-rolled on every frame, shapes would shimmer while you pan, exports would differ from the canvas, and two collaborators would see two different drawings.

Every element therefore carries a **seed**, and Draw ports the rough.js generator — including its exact Lehmer PRNG — to Swift. The same seed yields the same wobble in the live canvas, PNG, SVG, PDF, Quick Look thumbnail and on every peer. Canvas and exporters share one geometry pipeline, so “what you see” really is “what you export”.

See [`snippets/deterministic-rough-line.swift`](snippets/deterministic-rough-line.swift).

### 2. A live pen stroke never touches the document

Writing with an Apple Pencil produces up to 240 samples per second. Appending each one to the document would copy the scene, invalidate render caches and re-run SwiftUI for the whole board.

While the pen is down, the stroke lives in a separate `LiveStroke` layer: samples append in O(1), the outline is built in fixed-size pieces of which only the last one is rebuilt, predicted touches are drawn ahead of the pen to hide latency (and never stored), and late pressure estimates from the Pencil are patched in place. Only when the pen lifts is the simplified stroke committed to the board — as one undo step. A spatial index keeps hit testing, culling, box selection and snapping fast on large boards.

### 3. Hold to shape is geometry, not a model

“Draw a box and hold” must answer in a few milliseconds, work offline and never turn handwriting into a rectangle by accident. Instead of an ML model, the recogniser resamples the stroke, tests whether it closes, finds corners with Ramer–Douglas–Peucker and accepts a shape only when its fit error is small. Near-axis rotations snap straight, near-circles become circles, spirals are rejected because they never meet their start.

The recognised shape replaces the stroke **while the pen is still down**, with a haptic tick, and keeps scaling until you let go.

See [`snippets/shape-recognizer.swift`](snippets/shape-recognizer.swift).

### 4. Handwriting recognition by committee

Apple Vision is excellent at photographed text but unreliable on sparse whiteboard strokes — especially big block letters drawn with a mouse. Experiments showed it reads best at about 32 px letter height with strokes ~15 % of that height in a wide image, and that it occasionally swaps letters at one particular size (“HI” → “IH”).

Draw normalises the selected strokes independently of zoom and pen width, renders **five variants**, and lets them vote; recogniser settings escalate (accurate → language detection → fast) only when nothing is found. The recogniser is injectable, so the voting logic is unit-tested without Vision.

See [`snippets/handwriting-vote.swift`](snippets/handwriting-vote.swift).

### 5. Agents are visible, attributable and undoable

An agent that silently rewrites your board is a liability. In Draw, every MCP change goes through the same editor and undo stack as a user edit. A violet cursor labelled with the client's name (“Claude Code”) glides to each change and changed objects briefly glow; the view follows new content — but never while you are dragging, zooming or typing.

The conversation also works the other way: you can **mark objects for the agent** with a note. The request is stored in the board, shown as a badge, read by the agent via `get_requests` and answered with `resolve_request`. Agents can only undo their own changes unless they explicitly force it, and locked objects are protected the same way.

Tools are designed for language models: unknown keys come back as warnings with suggestions (“did you mean `strokeColor`?”), large boards are paged or summarised, and `layout_diagram` / `add_mermaid` let an agent describe *structure* while Draw handles placement.

### 6. Local is not automatically safe

Binding the MCP server to `127.0.0.1` keeps it off the network, but any web page in the user's browser can still try to talk to localhost, and DNS rebinding can make a foreign domain resolve to it. Draw therefore validates the `Host` header, rejects foreign browser `Origin`s, accepts only JSON bodies (blocking “simple” form posts), negotiates `MCP-Protocol-Version` per session and requires a bearer token stored in the Keychain, compared in constant time.

File access is bounded too: under App Sandbox the server can only open boards in the chosen boards folder (kept via security-scoped bookmark), `~/Downloads` and already known boards, and exports never overwrite.

See [`snippets/mcp-loopback-guard.swift`](snippets/mcp-loopback-guard.swift).

### 7. Collaboration that converges — even offline

Two people can edit the same board nearby, over SharePlay, or each on their own copy offline. All three cases use one merge model: **per-element last-writer-wins registers** stamped by a **hybrid logical clock**. Content and z-order are separate registers, so a concurrent restyle and reorder of the same object both survive; z-order uses fractional indices that only re-index the objects that actually moved.

Stamps, deletion records (kept 30 days) and z-indices are persisted in the `.draw` file, so diverged copies merge correctly when they meet again. Stamps too far in the future are rejected, so a device with a wrong clock cannot win every conflict. SharePlay messages stay under 60 KB; large boards are chunked, images travel once through `GroupSessionJournal` and are verified by checksum.

See [`snippets/hybrid-clock-merge.swift`](snippets/hybrid-clock-merge.swift).

### 8. The app is the platform's citizen, not just a canvas

The Quick Look thumbnail and preview extensions reuse the app's Core Graphics renderer without the editor, so Finder, Files and Spotlight show real boards — the preview is a vector PDF with one page per frame. App Intents expose “create board from template”, “add note”, “add image” and “export as image” to Shortcuts and Siri; when the board is closed, changes are written through coordinated file access so iCloud never sees a half-written file. The Share extension drops text, links and images into an App Group inbox that is only cleared once the items have landed on a board — nothing is lost if Draw isn't running.

---

## Product principles

- **Sketches invite feedback.** A hand-drawn look signals “this is a draft, change it”.
- **Native beats familiar.** Excalidraw's ideas, Apple's interaction model: Pencil, keyboard, menus, Quick Look, Shortcuts.
- **An agent's work must be reviewable.** Visible cursor, highlighted changes, one ⌘Z away.
- **Local first, cloud optional.** Recognition on device, MCP on loopback, collaboration without internet.
- **Open formats are a feature.** Boards round-trip to Excalidraw and export to SVG and PDF.

---

## Repository layout

```text
draw-showcase/
├── assets/
│   ├── app-icon.png
│   ├── app-icon-dark.png
│   └── hero.svg
├── snippets/
│   ├── deterministic-rough-line.swift
│   ├── handwriting-vote.swift
│   ├── hybrid-clock-merge.swift
│   ├── mcp-loopback-guard.swift
│   └── shape-recognizer.swift
├── ARCHITECTURE.md
├── LICENSE
├── README.md
└── SECURITY.md
```

The private production repository additionally contains the multiplatform SwiftUI app, the Quick Look and Share extensions, the MCP server and tools, collaboration transports, unit and UI tests, localisation catalogs, release configuration and signing setup.

---

## Full source

The full production source is private, but I am happy to grant read-only access for technical interviews. Reach out on [LinkedIn](https://www.linkedin.com/in/arman-samary-7a7104182/) or by email at [armansamary@gmail.com](mailto:armansamary@gmail.com).

---

## License

The selected excerpts in this repository are released under the [MIT License](LICENSE). The Draw application, branding, product design, documentation and full private codebase remain proprietary. Draw's Excalidraw-compatible format and alignment logic reference the MIT-licensed [Excalidraw](https://github.com/excalidraw/excalidraw) project; the hand-drawn renderer is a Swift port of the MIT-licensed [rough.js](https://github.com/rough-stuff/rough) algorithm.
