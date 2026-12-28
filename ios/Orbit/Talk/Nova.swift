import Foundation

/// The adapter to the user's own agent server, Hermes (the runtime behind NOVA). It uses only what that
/// server already offers: the OpenAI-style chat endpoint with streaming, `/v1/capabilities` and
/// `/v1/health`. See docs/NOVA.md for the whole contract.
final class NovaServer: TextAI {
    let searches = false      // it uses its own tools
    private let settings: Settings
    init(settings: Settings) { self.settings = settings }

    /// "nova.example.com", "https://…/v1" or "https://…/p/work" → "https://…/v1"; nil if it isn't an address.
    static func base(_ address: String) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = (isHome(text) ? "http://" : "https://") + text }
        while text.hasSuffix("/") { text.removeLast() }
        if !text.hasSuffix("/v1") { text += "/v1" }
        guard let url = URL(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme), let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// On your own network (where a key may travel without encryption).
    static func isHome(_ text: String) -> Bool {
        let host = String(text.split(separator: "/").first ?? "").split(separator: ":").first.map(String.init) ?? ""
        if host == "localhost" || host.hasSuffix(".local") || (!host.contains(".") && !host.isEmpty) { return true }
        let parts = host.split(separator: "."), n = parts.compactMap { UInt8($0) }
        guard parts.count == 4, n.count == 4 else { return false }   // "192.168.0.2.example.com" isn't at home
        return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1]))
            || (n[0] == 100 && (64...127).contains(n[1]))   // Tailscale
    }

    var problem: String? {
        if settings.novaAddress.isEmpty { return tr("Add your NOVA server's address in Settings", "Trage in den Einstellungen die Adresse deines NOVA-Servers ein") }
        guard let url = Self.base(settings.novaAddress) else { return tr("The NOVA server's address doesn't look right", "Die Adresse des NOVA-Servers stimmt nicht") }
        if url.scheme == "http", !Self.isHome(url.host() ?? "") { return tr("NOVA's address must start with https:// outside your own network", "Außerhalb deines eigenen Netzes muss NOVAs Adresse mit https:// beginnen") }
        return settings.novaToken.isEmpty ? tr("Add your NOVA key in Settings", "Trage in den Einstellungen deinen NOVA-Schlüssel ein") : nil
    }

    private func request(_ path: String, _ body: [String: Any]? = nil, session: String? = nil) throws -> URLRequest {
        if let problem { throw OrbitError(problem) }
        var request = URLRequest(url: Self.base(settings.novaAddress)!.appending(path: path), timeoutInterval: body == nil ? 15 : 180)
        request.setValue("Bearer \(settings.novaToken)", forHTTPHeaderField: "Authorization")
        if !settings.novaAccessId.isEmpty {
            request.setValue(settings.novaAccessId, forHTTPHeaderField: "CF-Access-Client-Id")
            request.setValue(settings.novaAccessSecret, forHTTPHeaderField: "CF-Access-Client-Secret")
        }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = JSON.data(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("nova:orbit:\(deviceId)", forHTTPHeaderField: "X-Hermes-Session-Key")   // its long-term memory of you
            if let session { request.setValue(session, forHTTPHeaderField: "X-Hermes-Session-Id") }
        }
        return request
    }

    private var deviceId: String {
        if settings.peerId.isEmpty { settings.peerId = UUID().uuidString.lowercased() }
        return settings.peerId
    }

    static func friendly(_ code: Int, _ body: String) -> String {
        switch code {
        case 401: return tr("NOVA didn't accept the key", "NOVA hat den Schlüssel abgelehnt")
        case 403: return tr("NOVA refused access (is a Cloudflare Access service token needed?)", "NOVA verweigert den Zugriff (fehlt ein Cloudflare-Access-Service-Token?)")
        case 404: return tr("There's no Hermes API at that address", "Unter dieser Adresse gibt es keine Hermes-API")
        case 429: return tr("NOVA is busy; try again in a moment", "NOVA ist beschäftigt; versuch es gleich noch einmal")
        case 500...: return tr("NOVA had a problem (\(code))", "NOVA hatte ein Problem (\(code))")
        default:
            let error = JSON.object(body)?.object("error")?.string("message") ?? ""
            return error.isEmpty ? tr("NOVA answered with error \(code)", "NOVA antwortete mit Fehler \(code)") : String(error.prefix(160))
        }
    }

    /// Whether it's there and takes the key. Returns what answered.
    func test() async throws -> String {
        let (data, response) = try await URLSession.shared.data(for: request("capabilities"))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw OrbitError(Self.friendly(code, String(decoding: data.prefix(1000), as: UTF8.self))) }
        guard let json = JSON.object(data), json.string("object").hasPrefix("hermes.") || json.string("platform") == "hermes-agent" else {
            throw OrbitError(tr("Something answered, but it isn't Hermes", "Etwas hat geantwortet, aber nicht Hermes"))   // e.g. a sign-in page
        }
        return "Hermes"
    }

    enum Piece: Sendable { case text(String), tool(String) }

    /// One line of the stream. `event` is the name given just before it.
    nonisolated static func read(_ line: String, event: inout String) -> Piece? {
        if line.hasPrefix("event:") { event = line.dropFirst(6).trimmingCharacters(in: .whitespaces); return nil }
        guard line.hasPrefix("data:") else { return nil }
        defer { event = "" }
        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard data != "[DONE]", let json = JSON.object(data) else { return nil }
        if event == "hermes.tool.progress" {
            let name = [json.string("label"), json.string("tool"), json.string("name"), json.object("tool")?.string("name") ?? ""].first { !$0.isEmpty }
            return name.map(Piece.tool)
        }
        guard let choice = json.list("choices").first else { return nil }
        let text = (choice.object("delta") ?? choice.object("message"))?["content"] as? String ?? ""
        return text.isEmpty ? nil : .text(text)
    }

    /// Streams an answer. Only a connection that never got through is tried again: Hermes may already
    /// have acted on a request it received.
    func stream(_ messages: [[String: Any]], session: String?, each: (Piece) -> Void) async throws {
        let request = try request("chat/completions", ["model": "hermes-agent", "stream": true, "messages": messages], session: session)
        var tries = 0
        while true {
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else {
                    var body = ""
                    for try await line in bytes.lines { body += line; if body.count > 2000 { break } }
                    throw OrbitError(Self.friendly(code, body))
                }
                let streaming = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.contains("event-stream") ?? false
                var event = "", whole = ""
                for try await line in bytes.lines {
                    if !streaming { whole += line }
                    else if let piece = Self.read(line, event: &event) { each(piece) }
                }
                if !streaming {   // the whole answer in one go
                    var none = ""
                    if let piece = Self.read("data:" + whole, event: &none) { each(piece) } else { throw OrbitError(tr("NOVA sent an odd answer", "NOVA hat unverständlich geantwortet")) }
                }
                return
            } catch let error as URLError where tries == 0 && [.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet].contains(error.code) {
                tries += 1
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    func talk(_ brief: Brief) -> any TextTalk { NovaTalk(self, brief) }

    static func content(_ text: String, _ photos: [Data]) -> Any {
        guard !photos.isEmpty else { return text }
        return [["type": "text", "text": text]] + photos.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]] as [String: Any] }
    }
}

/// One conversation. Hermes keeps its own memory too, by the session name.
private final class NovaTalk: TextTalk {
    private let server: NovaServer
    private let system: String
    private let waits: Set<String>
    private let session: String?
    private var history: [[String: Any]] = []

    init(_ server: NovaServer, _ brief: Brief) {
        self.server = server
        system = brief.instructions + TagReader.instructions(brief.tools)
        waits = Set(brief.tools.filter(\.waits).map(\.name))
        session = brief.instructions.isEmpty ? nil : UUID().uuidString.lowercased()
    }

    func add(_ text: String, photos: [Data]) { history.append(["role": "user", "content": NovaServer.content(text, photos)]) }

    func add(_ results: [(call: ToolCall, text: String)], photos: [Data]) {
        add("(Results from the iPhone's tools, for you, not from the person:\n\(results.map { "\($0.call.name): \($0.text)" }.joined(separator: "\n")))", photos: photos)
    }

    func reply(_ each: (TextPiece) -> Void) async throws -> [ToolCall] {
        var tags = TagReader(), done = 0, answer = "", asked: [ToolCall] = []
        let messages = (system.isEmpty ? [] : [["role": "system", "content": system]]) + history.suffix(24)
        // Photos are sent once, not again with every later message
        for i in history.indices {
            if let parts = history[i]["content"] as? [[String: Any]] { history[i]["content"] = (parts.first?.string("text") ?? "") + " (with a photo)" }
        }
        try await server.stream(messages, session: session) { piece in
            switch piece {
            case .tool(let name): each(.status("NOVA: \(name)…"))
            case .text(let text):
                answer += text
                each(.text(tags.take(text)))
                while done < tags.calls.count {
                    let call = tags.calls[done]
                    done += 1
                    if waits.contains(call.name) { asked.append(call) } else { each(.act(call)) }
                }
            }
        }
        try Task.checkCancellation()
        history.append(["role": "assistant", "content": answer])
        return asked
    }
}

/// Orbit's own abilities (eyes, neck, timers, music…) for a server that has no way of calling tools on the
/// iPhone: NOVA writes `[[name {"json":"arguments"}]]` in its answer, and this takes it out before the text is
/// spoken. It's only an agreement in the instructions; the server knows nothing about it.
struct TagReader {
    private var held = ""
    private(set) var calls: [ToolCall] = []

    /// Returns the words that can be spoken now. Anything that might be the start of a tag waits.
    mutating func take(_ text: String) -> String {
        held += text
        var out = ""
        while let open = held.range(of: "[[") {
            out += held[..<open.lowerBound]
            guard let close = Self.end(held[open.upperBound...]) else {
                held = String(held[open.lowerBound...])
                if held.count > 2000 { held = "" }   // never closed: not a tag, and nothing to read aloud
                return out
            }
            if let call = Self.parse(String(held[open.upperBound..<close.lowerBound])) { calls.append(call) }
            held = String(held[close.upperBound...])
        }
        if held.hasSuffix("[") { out += held.dropLast(); held = "[" } else { out += held; held = "" }
        return out
    }

    /// The `]]` that ends the tag, skipping brackets inside quoted text.
    private static func end(_ text: Substring) -> Range<String.Index>? {
        var quoted = false, escaped = false, i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if escaped { escaped = false }
            else if c == "\\" { escaped = quoted }
            else if c == "\"" { quoted.toggle() }
            else if c == "]", !quoted, text[i...].hasPrefix("]]") { return i..<text.index(i, offsetBy: 2) }
            i = text.index(after: i)
        }
        return nil
    }

    static func parse(_ inside: String) -> ToolCall? {
        let text = inside.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = String(text.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        guard !name.isEmpty else { return nil }
        let rest = text.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.isEmpty { return ToolCall(id: UUID().uuidString, name: name) }
        guard let args = JSON.object(rest) else { return nil }
        return ToolCall(id: UUID().uuidString, name: name, args: args)
    }

    static func instructions(_ tools: [ToolSpec]) -> String {
        guard !tools.isEmpty else { return "" }
        var t = "\n\nYou live in an iPhone on their desk (and may sit on a moving neck). Besides your own tools and services you can use the iPhone's. To use one, write it in "
            + "your answer exactly like this, on its own, with JSON arguments: [[express {\"expression\":\"happy\"}]] or [[now_playing {}]]. It's taken out before your words are spoken: never "
            + "mention it, explain it or put it in a code block. For the ones marked (answers), first say at most a few words, write it, and stop: the result comes back to you as the next "
            + "message, and you carry on from there. Everything else in your answer is read aloud, so write plain spoken sentences: no lists, headings, links, emojis or stage directions. "
            + "The iPhone's tools:\n"
        for tool in tools {
            let inputs = tool.inputs.isEmpty ? "" : " Arguments: " + JSON.text(tool.inputs) + (tool.required.isEmpty ? "" : " (needed: \(tool.required.joined(separator: ", ")))")
            t += "- \(tool.name)\(tool.waits ? " (answers)" : ""): \(tool.about)\(inputs)\n"
        }
        return t
    }
}

/// Cuts streamed text into sentences, so the first one can be spoken while the rest is still being thought up.
struct Sentences {
    private var held = ""
    mutating func take(_ text: String) -> [String] {
        held += text
        var out: [String] = []
        var start = held.startIndex, i = held.startIndex
        while i < held.endIndex {
            let next = held.index(after: i)
            let ends = held[i] == "\n" || (".!?…:".contains(held[i]) && next < held.endIndex && held[next].isWhitespace)
            // "z. B.", "Dr." and "3. " aren't the end of a sentence
            if ends, held[i] == "\n" || held.distance(from: start, to: i) >= 12 && !Self.short(held[start..<i]) {
                let sentence = held[start...i].trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty { out.append(sentence) }
                start = next
            }
            i = next
        }
        held = String(held[start...])
        return out
    }
    mutating func rest() -> String? {
        defer { held = "" }
        let last = held.trimmingCharacters(in: .whitespacesAndNewlines)
        return last.isEmpty ? nil : last
    }
    private static func short(_ text: Substring) -> Bool {
        let word = text.split(separator: " ").last ?? ""
        return word.count <= 1 || ["Dr", "Mr", "Ms", "Mrs", "St", "Nr", "ca", "bzw", "usw", "etc", "vs"].contains(String(word)) || word.allSatisfy(\.isNumber)
    }

    /// Leftover formatting that would sound silly out loud.
    static func plain(_ text: String) -> String {
        var t = text.replacing(/\[([^\]]+)\]\([^)]*\)/) { String($0.1) }.replacing(/https?:\/\/\S+/, with: "")
        for mark in ["**", "__", "`", "### ", "## ", "# "] { t = t.replacingOccurrences(of: mark, with: "") }
        if t.hasPrefix("- ") || t.hasPrefix("* ") { t.removeFirst(2) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
