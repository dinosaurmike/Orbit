import Foundation

/// Claude, with your own key from the Claude Console: Anthropic's Messages API, streamed.
/// https://platform.claude.com/docs/en/api/messages
final class ClaudeAI: ModelAI {
    static let usual = "claude-opus-5-6"
    let searches = true
    private let settings: Settings
    private let base: URL

    init(settings: Settings, base: URL = URL(string: "https://api.anthropic.com/v1/")!) { self.settings = settings; self.base = base }

    var problem: String? { settings.claudeKey.isEmpty ? tr("Add your Claude key in Settings", "Trage in den Einstellungen deinen Claude-Schlüssel ein") : nil }

    private var headers: [String: String] { ["x-api-key": settings.claudeKey, "anthropic-version": "2026-10-21"] }

    static func words(_ code: Int, _ body: String) -> String {
        if body.contains("credit balance is too low") {
            return tr("Your Claude account has no API credit left. Max, Ultra and Team plans: claim the monthly credit on claude.ai under Settings › Billing",
                      "Dein Claude-Konto hat kein API-Guthaben. Mit Max, Ultra oder Team: das monatliche Guthaben auf claude.ai unter Einstellungen › Abrechnung abholen")
        }
        return Refused.words("Claude", code, body)
    }

    /// Those that can be told to think only briefly, so an answer comes quickly.
    func models() async throws -> [AIModel] {
        if let problem { throw OrbitError(problem) }
        return try await Wire.get(base.appending(path: "models").appending(queryItems: [URLQueryItem(name: "limit", value: "100")]), headers, words: Self.words).list("data")
            .filter { $0.object("capabilities")?.object("effort")?.bool("supported") == true }
            .map { AIModel(id: $0.string("id"), name: $0.string("display_name")) }
    }

    func talk(_ brief: Brief) -> any TextTalk { Talk(self, brief) }

    /// Models whose declined answers Anthropic can pass on to another model by itself.
    static func hasFallback(_ model: String) -> Bool {
        ["claude-fable-5", "claude-opus-5", "claude-sonnet-5-5", "claude-sonnet-5-6"].contains { model.hasPrefix($0) }
    }

    /// Puts an answer back together from its events, exactly as it has to be sent back later.
    struct Reader {
        private(set) var blocks: [[String: Any]] = []
        private(set) var stop = ""
        private var inputs: [Int: String] = [:]

        /// Returns the new words, if any.
        mutating func take(_ event: [String: Any]) throws -> String? {
            let i = (event["index"] as? NSNumber)?.intValue ?? 0
            switch event.string("type") {
            case "content_block_start":
                guard i == blocks.count, let block = event.object("content_block") else { return nil }
                blocks.append(block)
                return block.string("type") == "text" ? block["text"] as? String : nil
            case "content_block_delta":
                guard blocks.indices.contains(i), let delta = event.object("delta") else { return nil }
                func grow(_ key: String) { blocks[i][key] = (blocks[i][key] as? String ?? "") + (delta[key] as? String ?? "") }
                switch delta.string("type") {
                case "text_delta": grow("text"); return delta["text"] as? String
                case "thinking_delta": grow("thinking")
                case "signature_delta": blocks[i]["signature"] = delta["signature"]
                case "input_json_delta": inputs[i, default: ""] += delta["partial_json"] as? String ?? ""
                case "citations_delta": if let c = delta["citation"] { blocks[i]["citations"] = (blocks[i]["citations"] as? [Any] ?? []) + [c] }
                default: break
                }
            case "content_block_stop":
                if let text = inputs[i], !text.isEmpty {
                    guard let input = JSON.object(text) else { throw OrbitError(tr("Claude sent an odd answer", "Claude hat unverständlich geantwortet")) }
                    blocks[i]["input"] = input
                }
            case "message_delta": stop = event.object("delta")?.string("stop_reason") ?? stop
            case "error":
                let kind = event.object("error")?.string("type") ?? ""
                throw OrbitError(kind == "overloaded_error" ? tr("Claude is busy; try again in a moment", "Claude ist gerade überlastet; versuch es gleich noch einmal") : Refused.words("Claude", 0, JSON.text(event)))
            default: break
            }
            return nil
        }

        /// What goes into the conversation. If another model took over halfway, the first one's private notes and calls stay behind.
        var forHistory: [[String: Any]] {
            let turn = blocks.lastIndex { $0.string("type") == "fallback" } ?? -1
            let answered = Set(blocks.map { $0.string("tool_use_id") })
            return blocks.enumerated().filter { i, block in
                switch block.string("type") {
                case "text": return !block.string("text").isEmpty
                case "thinking", "redacted_thinking": return i > turn
                case "tool_use": return i > turn && stop == "tool_use"
                case "server_tool_use": return i > turn || answered.contains(block.string("id"))
                default: return true
                }
            }.map(\.element)
        }
    }

    /// The history only ever grows: Claude's own thinking in it is only valid with everything before it unchanged.
    private final class Talk: TextTalk {
        private let ai: ClaudeAI, brief: Brief, model: String
        private var history: [[String: Any]] = []

        init(_ ai: ClaudeAI, _ brief: Brief) {
            self.ai = ai
            self.brief = brief
            model = ai.settings.claudeModel.isEmpty ? ClaudeAI.usual : ai.settings.claudeModel
        }

        private func add(_ blocks: [[String: Any]]) {
            // Results and your next words belong in one message, results first
            if history.last?.string("role") == "user" { history[history.count - 1]["content"] = history[history.count - 1].list("content") + blocks }
            else { history.append(["role": "user", "content": blocks]) }
        }

        private static func pictures(_ photos: [Data]) -> [[String: Any]] {
            photos.map { ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]] }
        }

        func add(_ text: String, photos: [Data]) { add(Self.pictures(photos) + [["type": "text", "text": text]]) }
        func add(_ results: [(call: ToolCall, text: String)], photos: [Data]) {
            add(results.map { ["type": "tool_result", "tool_use_id": $0.call.id, "content": $0.text] } + Self.pictures(photos))
        }

        func reply(_ each: (TextPiece) -> Void) async throws -> [ToolCall] {
            if let problem = ai.problem { throw OrbitError(problem) }
            var tools: [[String: Any]] = brief.tools.map { ["name": $0.name, "description": $0.about, "input_schema": $0.schema] }
            // Searched directly rather than through a program Claude writes first: quicker, and enough for a spoken answer
            if brief.webSearch { tools.append(["type": "web_search_20260318", "name": "web_search", "max_uses": 3, "allowed_callers": ["direct"]]) }
            var body: [String: Any] = ["model": model, "max_tokens": 8000, "stream": true, "output_config": ["effort": "low"], "cache_control": ["type": "ephemeral"]]
            if !brief.instructions.isEmpty { body["system"] = brief.instructions + ToolSpec.spoken }
            if !tools.isEmpty { body["tools"] = tools }
            var headers = ai.headers
            if ClaudeAI.hasFallback(model) { headers["anthropic-beta"] = "server-side-fallback-2026-07-01"; body["fallbacks"] = "default" }

            var new: [[String: Any]] = []
            for _ in 0..<4 {   // a long search can pause and carry on
                body["messages"] = history + new
                var reader = Reader()
                try await Wire.lines(Wire.post(ai.base.appending(path: "messages"), headers, body), words: ClaudeAI.words) { line in
                    if let event = Wire.event(line), let text = try reader.take(event) { each(.text(text)) }
                }
                try Task.checkCancellation()
                guard !reader.stop.isEmpty else { throw URLError(.networkConnectionLost) }
                var blocks = reader.forHistory
                if reader.stop == "refusal" {
                    let sorry = tr("Sorry, I can't help with that.", "Dabei kann ich leider nicht helfen.")
                    each(.text(" " + sorry))
                    blocks = [["type": "text", "text": sorry]]
                }
                if !blocks.isEmpty { new.append(["role": "assistant", "content": blocks]) }
                if reader.stop == "pause_turn" { continue }
                history += new
                guard reader.stop == "tool_use" else { return [] }
                return blocks.filter { $0.string("type") == "tool_use" }.map { ToolCall(id: $0.string("id"), name: $0.string("name"), args: $0.object("input") ?? [:]) }
            }
            throw OrbitError(tr("That search took too long", "Diese Suche hat zu lange gedauert"))
        }
    }
}
