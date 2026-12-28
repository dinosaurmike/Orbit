import Foundation

/// Models hosted by NVIDIA, with a free key from build.nvidia.com: the OpenAI-style chat endpoint.
/// https://docs.api.nvidia.com/nim/reference/llm-apis
final class NvidiaAI: ModelAI {
    static let usual = "nvidia/nemotron-3.5-super-vl-120b-a12b"   // sees pictures and uses tools
    let searches = false
    private let settings: Settings
    private let base: URL

    init(settings: Settings, base: URL = URL(string: "https://integrate.api.nvidia.com/v1/")!) { self.settings = settings; self.base = base }

    var problem: String? { settings.nvidiaKey.isEmpty ? tr("Add your NVIDIA key in Settings", "Trage in den Einstellungen deinen NVIDIA-Schlüssel ein") : nil }

    /// NVIDIA lists everything it hosts; only some of it can hold a conversation.
    static func chats(_ id: String) -> Bool {
        !["embed", "guard", "safety", "clip", "translate", "detector", "calibration", "gliner", "topic-control", "decision", "decider", "starcoder", "cosmos", "retriever", "rerank", "parse"].contains { id.contains($0) }
    }

    func models() async throws -> [AIModel] {
        try await Wire.get(base.appending(path: "models"), [:]) { Refused.words("NVIDIA", $0, $1) }.list("data")
            .map { $0.string("id") }.filter(Self.chats).sorted().map { AIModel(id: $0, name: $0) }
    }

    func talk(_ brief: Brief) -> any TextTalk { Talk(self, brief) }

    private final class Talk: TextTalk {
        private let ai: NvidiaAI, tools: [[String: Any]], model: String
        private var history: [[String: Any]]

        init(_ ai: NvidiaAI, _ brief: Brief) {
            self.ai = ai
            tools = OpenModels.tools(brief)
            history = brief.instructions.isEmpty ? [] : [["role": "system", "content": brief.instructions + ToolSpec.spoken]]
            model = ai.settings.nvidiaModel.isEmpty ? NvidiaAI.usual : ai.settings.nvidiaModel
        }

        func add(_ text: String, photos: [Data]) { history.append(["role": "user", "content": NovaServer.content(text, photos)]) }
        func add(_ results: [(call: ToolCall, text: String)], photos: [Data]) {
            history += results.map { ["role": "tool", "tool_call_id": $0.call.id, "content": $0.text] }
            if !photos.isEmpty { add("(The picture you asked for.)", photos: photos) }
        }

        func reply(_ each: (TextPiece) -> Void) async throws -> [ToolCall] {
            if let problem = ai.problem { throw OrbitError(problem) }
            var body: [String: Any] = ["model": model, "stream": true, "max_tokens": 2048]
            if !tools.isEmpty { body["tools"] = tools }
            if model.hasPrefix("nvidia/nemotron") { body["chat_template_kwargs"] = ["enable_thinking": false] }   // answers at once
            var reader = Reader()
            var past = history
            try await OpenModels.withPhotos(&past) { messages in
                body["messages"] = messages
                let request = Wire.post(ai.base.appending(path: "chat/completions"), ["Authorization": "Bearer \(ai.settings.nvidiaKey)", "Accept": "text/event-stream"], body)
                try await Wire.lines(request, words: { Refused.words("NVIDIA", $0, $1) }) { line in
                    if let event = Wire.event(line), let text = try reader.take(event) { each(.text(text)) }
                }
            }
            try Task.checkCancellation()
            guard reader.finished else { throw URLError(.networkConnectionLost) }
            history = past + [reader.message]
            return reader.calls
        }
    }

    /// Puts a streamed answer back together; tool calls arrive in pieces.
    struct Reader {
        private(set) var finished = false
        private var text = ""
        private var parts: [(id: String, name: String, args: String)] = []

        mutating func take(_ event: [String: Any]) throws -> String? {
            if event["error"] != nil { throw OrbitError(Refused.words("NVIDIA", 0, JSON.text(event))) }
            guard let choice = event.list("choices").first else { return nil }
            if !choice.string("finish_reason").isEmpty { finished = true }
            guard let delta = choice.object("delta") else { return nil }
            for piece in delta.list("tool_calls") {
                let i = (piece["index"] as? NSNumber)?.intValue ?? 0
                guard (0..<32).contains(i) else { continue }
                while parts.count <= i { parts.append((UUID().uuidString, "", "")) }
                if !piece.string("id").isEmpty { parts[i].id = piece.string("id") }
                parts[i].name += piece.object("function")?.string("name") ?? ""
                parts[i].args += piece.object("function")?["arguments"] as? String ?? ""
            }
            let new = delta["content"] as? String ?? ""
            text += new
            return new.isEmpty ? nil : new
        }

        var calls: [ToolCall] { parts.filter { !$0.name.isEmpty }.map { ToolCall(id: $0.id, name: $0.name, args: JSON.object($0.args) ?? [:]) } }
        var message: [String: Any] {
            var out: [String: Any] = ["role": "assistant", "content": text]
            if !calls.isEmpty { out["tool_calls"] = calls.map { ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": JSON.text($0.args)]] as [String: Any] } }
            return out
        }
    }
}

/// Ollama: models on your own computer, or in Ollama's cloud with a key. Its own chat endpoint, because only
/// that one can be told how much of the conversation to keep in mind (small Macs would forget most of it).
/// https://docs.ollama.com/api/chat
final class OllamaAI: ModelAI {
    static let cloud = "https://ollama.com"
    let searches = false
    private let settings: Settings
    init(settings: Settings) { self.settings = settings }

    /// "192.168.1.5", "mac.local:11434", "https://ollama.com" → where its interface starts; nil if it isn't an address.
    static func base(_ address: String) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        for end in ["/api", "/v1"] where text.hasSuffix(end) { text.removeLast(end.count) }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = (NovaServer.isHome(text) ? "http://" : "https://") + text }
        guard var parts = URLComponents(string: text), let scheme = parts.scheme, ["http", "https"].contains(scheme), let host = parts.host, !host.isEmpty else { return nil }
        if parts.port == nil && scheme == "http" { parts.port = 11434 }
        return parts.url?.appending(path: "api/")
    }

    private var isCloud: Bool { Self.base(settings.ollamaAddress)?.host() == "ollama.com" }

    var problem: String? {
        if settings.ollamaAddress.isEmpty { return tr("Add your Ollama computer's address in Settings", "Trage in den Einstellungen die Adresse deines Ollama-Rechners ein") }
        guard let url = Self.base(settings.ollamaAddress) else { return tr("Ollama's address doesn't look right", "Die Adresse von Ollama stimmt nicht") }
        if url.scheme == "http", !NovaServer.isHome(url.host() ?? "") { return tr("Ollama's address must start with https:// outside your own network", "Außerhalb deines eigenen Netzes muss die Adresse von Ollama mit https:// beginnen") }
        return isCloud && settings.ollamaKey.isEmpty ? tr("Ollama's cloud needs a key", "Für die Ollama-Cloud brauchst du einen Schlüssel") : nil
    }

    private var headers: [String: String] { settings.ollamaKey.isEmpty ? [:] : ["Authorization": "Bearer \(settings.ollamaKey)"] }

    private static func words(_ code: Int, _ body: String) -> String {
        if body.contains("does not support tools") { return tr("This Ollama model can't use tools; choose another", "Dieses Ollama-Modell kann keine Werkzeuge benutzen; wähle ein anderes") }
        return Refused.words("Ollama", code, body)
    }

    /// Those that can use Orbit's tools, where Ollama says so.
    func models() async throws -> [AIModel] {
        if let problem { throw OrbitError(problem) }
        return try await Wire.get(Self.base(settings.ollamaAddress)!.appending(path: "tags"), headers, words: Self.words).list("models")
            .filter { ($0["capabilities"] as? [String])?.contains("tools") ?? true }
            .map { AIModel(id: $0.string("name"), name: $0.string("name")) }.sorted { $0.name < $1.name }
    }

    func talk(_ brief: Brief) -> any TextTalk { Talk(self, brief) }

    private final class Talk: TextTalk {
        private let ai: OllamaAI, tools: [[String: Any]]
        private var history: [[String: Any]]

        init(_ ai: OllamaAI, _ brief: Brief) {
            self.ai = ai
            tools = OpenModels.tools(brief)
            history = brief.instructions.isEmpty ? [] : [["role": "system", "content": brief.instructions + ToolSpec.spoken]]
        }

        func add(_ text: String, photos: [Data]) {
            history.append(["role": "user", "content": text])
            if !photos.isEmpty { history[history.count - 1]["images"] = photos.map { $0.base64EncodedString() } }
        }
        func add(_ results: [(call: ToolCall, text: String)], photos: [Data]) {
            history += results.map { ["role": "tool", "tool_name": $0.call.name, "content": $0.text] }
            if !photos.isEmpty { add("(The picture you asked for.)", photos: photos) }
        }

        func reply(_ each: (TextPiece) -> Void) async throws -> [ToolCall] {
            if let problem = ai.problem { throw OrbitError(problem) }
            if ai.settings.ollamaModel.isEmpty {
                guard let first = try await ai.models().first else { throw OrbitError(tr("Ollama has no model that can use tools yet", "Ollama hat noch kein Modell, das Werkzeuge benutzen kann")) }
                ai.settings.ollamaModel = first.id
            }
            var body: [String: Any] = ["model": ai.settings.ollamaModel, "stream": true, "think": false, "keep_alive": "30m"]
            if !tools.isEmpty { body["tools"] = tools }
            if !ai.isCloud { body["options"] = ["num_ctx": 16_384] }
            var text = "", calls: [ToolCall] = [], finished = false
            var past = history
            try await OpenModels.withPhotos(&past) { messages in
                body["messages"] = messages
                try await Wire.lines(Wire.post(OllamaAI.base(ai.settings.ollamaAddress)!.appending(path: "chat"), ai.headers, body), words: OllamaAI.words) { line in
                    guard let event = JSON.object(line) else { return }
                    if !event.string("error").isEmpty { throw OrbitError("Ollama: " + event.string("error").prefix(200)) }
                    if event.bool("done") == true { finished = true }
                    guard let message = event.object("message") else { return }
                    for f in message.list("tool_calls").compactMap({ $0.object("function") }) { calls.append(ToolCall(id: UUID().uuidString, name: f.string("name"), args: f.object("arguments") ?? [:])) }
                    if let new = message["content"] as? String, !new.isEmpty { text += new; each(.text(new)) }
                }
            }
            try Task.checkCancellation()
            guard finished else { throw URLError(.networkConnectionLost) }
            var message: [String: Any] = ["role": "assistant", "content": text]
            if !calls.isEmpty { message["tool_calls"] = calls.map { ["function": ["name": $0.name, "arguments": $0.args] as [String: Any]] } }
            history = past + [message]
            return calls
        }
    }
}

private enum OpenModels {
    static func tools(_ brief: Brief) -> [[String: Any]] {
        brief.tools.map { ["type": "function", "function": ["name": $0.name, "description": $0.about, "parameters": $0.schema] as [String: Any]] }
    }

    /// Sends the conversation; if the model turns out not to see pictures, once more with a note instead.
    /// Afterwards pictures are only mentioned: they're big, and have been answered.
    static func withPhotos(_ history: inout [[String: Any]], _ send: ([[String: Any]]) async throws -> Void) async throws {
        func has(_ message: [String: Any]) -> Bool { message["images"] != nil || message["content"] is [[String: Any]] }
        func without(_ note: String) -> [[String: Any]] {
            history.map { old in
                guard has(old) else { return old }
                var new = old
                new["images"] = nil
                new["content"] = ((old["content"] as? [[String: Any]])?.first?.string("text") ?? old.string("content")) + " " + note
                return new
            }
        }
        guard history.contains(where: has) else { try await send(history); return }
        do {
            try await send(history)
            history = without("(There was a picture here.)")
        } catch let error as Refused where [400, 404, 415, 422, 500].contains(error.code) {
            let blind = without("(There was a picture, but you can't see pictures. Say so.)")
            try await send(blind)
            history = blind
        }
    }
}
