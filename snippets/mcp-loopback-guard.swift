import Foundation

/// Curated excerpt: the Mac app embeds a Streamable-HTTP MCP server so AI agents can read
/// and edit boards. It binds to 127.0.0.1 only — but "local" is not a security boundary on
/// its own: any web page in the user's browser can try to reach localhost, and DNS
/// rebinding can make a foreign domain resolve to 127.0.0.1.
///
/// So every request must address this server by a loopback Host, carry no foreign browser
/// Origin, and (by default) present a bearer token kept in the Keychain.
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
        // … bearer token, MCP-Protocol-Version negotiation, JSON-RPC dispatch
    }
}
