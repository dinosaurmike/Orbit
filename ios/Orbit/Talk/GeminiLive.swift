import Foundation

/// Google's Gemini Live: one WebSocket, your voice in, its voice out. Ported from GeminiLive.kt.
final class GeminiLive: Brain {
    var onEvent: (BrainEvent) -> Void = { _ in }
    let working = false

    private let settings: Settings
    private var socket: URLSessionWebSocketTask?
    private var brief = Brief()
    private var ready = false
    /// Lets a conversation carry on over a fresh connection (Google ends each one after a while).
    private var resumeHandle: String?
    // Newer features Google may refuse in combination; switched off by themselves if it does
    private var searchAccepted = true
    private var naturalAccepted = true
    private var usingSearch = false
    private var usingNatural = false

    static let google = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!

    private let address: URL
    init(settings: Settings, address: URL = GeminiLive.google) { self.settings = settings; self.address = address }

    var problem: String? { settings.geminiKey.isEmpty ? "No Gemini API key yet" : nil }

    func open(_ brief: Brief) {
        self.brief = brief
        resumeHandle = nil
        connect()
    }

    func close() {
        let old = socket
        socket = nil
        ready = false
        resumeHandle = nil
        old?.cancel(with: .normalClosure, reason: nil)
    }

    func hush() {}   // Gemini notices by itself when you talk over it

    private func connect() {
        ready = false
        usingSearch = brief.webSearch && searchAccepted
        usingNatural = brief.natural && naturalAccepted
        var request = URLRequest(url: address, timeoutInterval: 15)
        request.setValue(settings.geminiKey, forHTTPHeaderField: "x-goog-api-key")   // never in the address
        let ws = URLSession.shared.webSocketTask(with: request)
        ws.maximumMessageSize = 16 << 20
        socket = ws
        ws.resume()
        send(["setup": Self.setup(brief, model: settings.geminiModel, voice: settings.voice, search: usingSearch,
                                  natural: usingNatural, resume: resumeHandle)])
        Task { await listen(ws) }
        Task {   // still not ready after 15 s: treat it as a hiccup
            try? await Task.sleep(for: .seconds(15))
            if ws === socket, !ready { ended(ws, code: 0, detail: "timed out", offline: false) }
        }
        Task {
            while ws === socket {
                try? await Task.sleep(for: .seconds(20))
                if ws === socket { ws.sendPing { _ in } }
            }
        }
    }

    private func listen(_ ws: URLSessionWebSocketTask) async {
        while ws === socket {
            do {
                switch try await ws.receive() {
                case .data(let data): if let message = JSON.object(data) { handle(message, ws) }
                case .string(let text): if let message = JSON.object(text) { handle(message, ws) }
                @unknown default: break
                }
            } catch {
                guard ws === socket else { return }
                let http = (ws.response as? HTTPURLResponse)?.statusCode ?? 0
                let offline = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed]
                    .contains((error as? URLError)?.code)
                let reason = ws.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? error.localizedDescription
                let code = ws.closeCode != .invalid ? ws.closeCode.rawValue : (http == 101 ? 0 : http)
                log.notice("Gemini closed: \(code) \(reason, privacy: .public)")
                ended(ws, code: code, detail: reason, offline: offline)
                return
            }
        }
    }

    private func ended(_ ws: URLSessionWebSocketTask, code: Int, detail: String, offline: Bool) {
        guard ws === socket else { return }
        socket = nil
        ws.cancel(with: .goingAway, reason: nil)
        // Refused before it got going: try without the newer features, then without web search
        if !ready && !offline && [1007, 1008, 1003, 400].contains(code) && (usingNatural || usingSearch) {
            if usingNatural { naturalAccepted = false } else { searchAccepted = false }
            connect()
            return
        }
        ready = false
        let retry = !offline && [0, 1001, 1005, 1006, 1011, 1012, 1013].contains(code) || (500...599).contains(code)
        onEvent(.closed(Self.friendly(code, detail, offline: offline), retry: retry, offline: offline))
    }

    /// What went wrong, in plain words (the details go to the log).
    static func friendly(_ code: Int, _ detail: String, offline: Bool) -> String {
        if offline { return tr("Offline · no internet", "Offline · kein Internet") }
        let text = detail.lowercased()
        if code == 1000 { return tr("Bye for now", "Bis bald") }
        if text.contains("quota") || text.contains("exhausted") || text.contains("rate limit") || code == 429 {
            return tr("I've talked a lot today. Google's free allowance refills soon", "Ich habe heute viel geredet. Googles Gratis-Kontingent füllt sich bald wieder")
        }
        if text.contains("api key") || text.contains("permission") || code == 401 || code == 403 {
            return tr("My key isn't working. Check it in settings", "Mein Schlüssel funktioniert nicht. Prüfe ihn in den Einstellungen")
        }
        if text.contains("model"), text.contains("not found") || text.contains("not supported") {
            return tr("Google doesn't offer this voice model any more. Pick another in settings", "Google bietet dieses Sprachmodell nicht mehr an. Wähle in den Einstellungen ein anderes")
        }
        if text.contains("timed out") || text.contains("timeout") { return tr("Google's taking too long to answer. Try again in a minute", "Google braucht zu lange. Versuch es gleich noch einmal") }
        if [1011, 1013].contains(code) || code >= 500 && code < 600 { return tr("Google's having a moment. Try again shortly", "Google hat gerade Probleme. Versuch es gleich noch einmal") }
        return tr("I lost the connection to Google", "Ich habe die Verbindung zu Google verloren")
    }

    // MARK: What Google sends

    private func handle(_ message: [String: Any], _ ws: URLSessionWebSocketTask) {
        if message["setupComplete"] != nil {
            ready = true
            onEvent(.ready)
        }
        if let update = message.object("sessionResumptionUpdate"), update.bool("resumable") == true {
            let handle = update.string("newHandle")
            if !handle.isEmpty { resumeHandle = handle }
        }
        if message["goAway"] != nil {   // about to close: carry on over a new connection
            socket = nil
            ws.cancel(with: .normalClosure, reason: nil)
            onEvent(.status("Reconnecting…"))
            connect()
            return
        }
        if let calls = message.object("toolCall")?.list("functionCalls"), !calls.isEmpty {
            onEvent(.tools(calls.map { ToolCall(id: $0.string("id"), name: $0.string("name"), args: $0.object("args") ?? [:]) }))
        }
        guard let content = message.object("serverContent") else { return }
        if content.bool("interrupted") == true { onEvent(.interrupted) }
        if let words = content.object("inputTranscription")?["text"] as? String { onEvent(.heard(words)) }
        if let words = content.object("outputTranscription")?["text"] as? String { onEvent(.said(words)) }
        for part in content.object("modelTurn")?.list("parts") ?? [] {
            if let data = part.object("inlineData")?["data"] as? String, let pcm = Data(base64Encoded: data) { onEvent(.audio(pcm)) }
        }
        if content.bool("turnComplete") == true { onEvent(.turnDone) }
    }

    // MARK: What Orbit sends

    private func send(_ message: [String: Any]) {
        socket?.send(.string(JSON.text(message))) { error in
            if let error { log.debug("Gemini send: \(error.localizedDescription, privacy: .public)") }
        }
    }

    func hear(_ samples: [Int16]) {
        guard ready else { return }
        let data = samples.withUnsafeBytes { Data($0) }.base64EncodedString()
        send(["realtimeInput": ["audio": ["mimeType": "audio/pcm;rate=16000", "data": data]]])
    }

    func tell(_ text: String) { say([["text": text]], complete: true) }

    /// The photo goes into the conversation in order, before the look is answered. (Sent as live video it
    /// could arrive after Gemini has already started describing it.)
    func show(_ jpeg: Data, caption: String) {
        say([["text": "(\(caption))"], ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]], complete: false)
    }

    private func say(_ parts: [[String: Any]], complete: Bool) {
        send(["clientContent": ["turns": [["role": "user", "parts": parts]], "turnComplete": complete]])
    }

    func answer(_ call: ToolCall, _ result: String, silent: Bool) {
        var response: [String: Any] = ["result": result]
        if silent { response["scheduling"] = "SILENT" }   // nothing to say about it
        var answer: [String: Any] = ["name": call.name, "response": response]
        if !call.id.isEmpty { answer["id"] = call.id }
        send(["toolResponse": ["functionResponses": [answer]]])
    }

    static func setup(_ brief: Brief, model: String, voice: String, search: Bool, natural: Bool, resume: String?) -> [String: Any] {
        var generation: [String: Any] = [
            "responseModalities": ["AUDIO"],
            "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": voice]]]
        ]
        if natural { generation["enableAffectiveDialog"] = true }
        var tools: [[String: Any]] = []
        if !brief.tools.isEmpty { tools.append(["functionDeclarations": brief.tools.map(declare)]) }
        if search { tools.append(["googleSearch": [String: Any]()]) }
        var setup: [String: Any] = [
            "model": "models/" + model,
            "contextWindowCompression": ["slidingWindow": [String: Any]()],   // past Google's 15 minute limit
            "sessionResumption": resume.map { ["handle": $0] } ?? [String: String](),
            "generationConfig": generation,
            "systemInstruction": ["parts": [["text": brief.instructions]]],
            "outputAudioTranscription": [String: Any](),
            "inputAudioTranscription": [String: Any]()   // how Orbit tells your words from a noise
        ]
        if natural { setup["proactivity"] = ["proactiveAudio": true] }   // may stay quiet when it isn't meant
        if !tools.isEmpty { setup["tools"] = tools }
        return setup
    }

    private static func declare(_ tool: ToolSpec) -> [String: Any] {
        var out: [String: Any] = ["name": tool.name, "description": tool.about]
        if !tool.inputs.isEmpty {
            out["parameters"] = ["type": "object", "properties": tool.inputs, "required": tool.required]
        }
        if !tool.waits { out["behavior"] = "NON_BLOCKING" }
        return out
    }
}
