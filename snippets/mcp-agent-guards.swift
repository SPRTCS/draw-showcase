// Draw: the local MCP server and the rules that keep agent edits reviewable
//
// What it is: two layers of the Mac app's embedded MCP server (Streamable HTTP on
// Network.framework). The transport layer decides who may talk to the server at all. The tool
// layer decides what an agent's change looks like once it is accepted.
//
// Why it is interesting: binding to 127.0.0.1 is not a security boundary on its own. Any web
// page in the user's browser can send requests to localhost, and DNS rebinding can make a
// foreign domain resolve to it. So every request needs a loopback Host header, no foreign
// browser Origin, a JSON body and (by default) a bearer token from the Keychain, compared in
// constant time.
// Once inside, every agent change goes through the same document and UndoManager as a user
// edit, under an action name that starts with "Agent". The user sees a labelled agent pointer
// and a highlight on what changed. An agent may only undo agent changes unless it passes
// `force`, and it is turned away while the user is dragging or typing.
//
// Excerpt, trimmed for reading.

import Foundation

// MARK: Transport

extension MCPServer {
    /// Loopback http origin without path or credentials (any port).
    static func isAllowedOrigin(_ value: String) -> Bool {
        guard let u = URLComponents(string: value), u.scheme == "http",
              u.user == nil, u.password == nil, u.query == nil, u.fragment == nil,
              u.path.isEmpty || u.path == "/" else { return false }
        return ["localhost", "127.0.0.1", "[::1]", "::1"].contains(u.host?.lowercased() ?? "")
    }

    /// A browser Origin must be exactly this server: loopback host and our port.
    static func isOwnOrigin(_ value: String, port: UInt16) -> Bool {
        guard isAllowedOrigin(value), let u = URLComponents(string: value) else { return false }
        return u.port == Int(port)
    }

    /// The Host header must name a loopback host; if it carries a port it must be ours.
    static func isAllowedHost(_ host: String, port: UInt16) -> Bool {
        guard isAllowedOrigin("http://" + host), let u = URLComponents(string: "http://" + host) else { return false }
        return u.port == nil || u.port == Int(port)
    }

    /// POST bodies must be JSON if a Content-Type is given (blocks browser "simple" form posts).
    static func isJSONContentType(_ header: String?) -> Bool {
        guard let header, let type = mediaTypes(header).first, !type.isEmpty else { return true }
        return type == "application/json" || type.hasSuffix("+json")
    }

    /// Token comparison that does not leak the matching prefix length through timing.
    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in x.indices { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    func handle(_ req: HTTPRequest) async -> HTTPResponse {
        // DNS-rebinding protection: only requests addressed to and coming from this server.
        guard let host = req.headers["host"] else { return .json(400, ["error": "Missing Host header"]) }
        guard Self.isAllowedHost(host, port: port) else { return .json(403, ["error": "Host not allowed"]) }
        if let origin = req.headers["origin"], !Self.isOwnOrigin(origin, port: port) {
            return .json(403, ["error": "Origin not allowed"])
        }
        // … bearer token, MCP-Protocol-Version negotiation (2024-11-05 … 2025-11-25), JSON-RPC dispatch
    }
}

// MARK: Agent changes

extension MCPTools {
    /// Every agent edit: one undoable step under an "Agent: …" action name.
    func agentApply(_ doc: BoardDocument, _ entry: BoardRegistry.Entry, _ name: String,
                    _ change: (inout Scene) throws -> Void) rethrows -> Bool {
        try doc.asAgent { try doc.apply(name, undoManager: entry.undoManager, change) }
    }

    /// Feedback after an agent change: violet highlight, the agent pointer (labelled with the
    /// MCP client's name) at the centre of the changed elements and, if `reveal`, scrolling them
    /// into view. `reveal` never moves the camera while the user drags, pinches or edits text.
    func didChange(_ entry: BoardRegistry.Entry, _ doc: BoardDocument, ids: Set<String>, reveal: Bool = true) {
        guard !ids.isEmpty else { return }
        highlight(doc, ids)
        let rect = doc.scene.bounds(of: ids)
        showPresence(doc, at: rect)
        if reveal, let rect { entry.editor?.reveal(rect) }
    }

    func undoRedo(_ args: [String: Any], redo: Bool) throws -> [String: Any] {
        let (id, entry, doc) = try board(args)
        guard let undoManager = entry.undoManager else { throw ToolError("Board '\(id)' has no undo history") }
        guard !doc.isInteracting, entry.editor?.interactionActive != true else {
            throw ToolError("The user is dragging or editing text on board '\(id)'. Try again in a moment.")
        }
        let possible = redo ? undoManager.canRedo : undoManager.canUndo
        guard possible else { throw ToolError("Nothing to \(redo ? "redo" : "undo") on board '\(id)'") }
        let name = redo ? undoManager.redoActionName : undoManager.undoActionName
        // Agent action names start with "Agent" in every language (see the string catalog).
        guard args["force"] as? Bool == true || name.hasPrefix("Agent") else {
            throw ToolError("The last \(redo ? "undone " : "")change on board '\(id)' was made by the user ('\(name)'). Pass force: true to \(redo ? "redo" : "undo") it anyway.")
        }
        doc.asAgent { if redo { undoManager.redo() } else { undoManager.undo() } }
        showPresence(doc, at: doc.scene.contentBounds)
        return result([redo ? "redone" : "undone": name, "canUndo": undoManager.canUndo, "canRedo": undoManager.canRedo])
    }
}

// Unknown keys in tool arguments are skipped, but never silently: each one comes back in the
// result as a warning such as "unknown key '…' on … was ignored", with a "did you mean" suggestion
// when a known key is close.
