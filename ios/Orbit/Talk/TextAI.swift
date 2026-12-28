import Foundation

/// An AI that reads and writes text. The iPhone listens and speaks for it (see `TextBrain`), so adding
/// another one means writing only this: how to ask it something, and how to hold a conversation.
protocol TextAI: AnyObject {
    /// Why it can't be used yet, in words, or nil.
    var problem: String? { get }
    /// It can look things up on the web by itself.
    var searches: Bool { get }
    func talk(_ brief: Brief) -> any TextTalk
}

extension TextAI {
    /// One question outside any conversation: the diary, homework, finding the screen.
    func ask(_ prompt: String, search: Bool = false, photos: [Data] = []) async throws -> String {
        let talk = talk(Brief(webSearch: search && searches))
        talk.add(prompt, photos: photos)
        var text = ""
        _ = try await talk.reply { if case .text(let t) = $0 { text += t } }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw OrbitError(tr("The AI sent an empty answer", "Die KI hat leer geantwortet")) }
        return clean
    }

    /// Whether the key and the model really work: asks one tiny question.
    func test() async throws -> String {
        _ = try await ask("Reply with just: OK")
        return tr("It works", "Funktioniert")
    }
}

/// Text AIs that offer a choice of models.
protocol ModelAI: TextAI {
    func models() async throws -> [AIModel]
}

struct AIModel: Identifiable, Equatable { var id: String; var name: String }

/// One conversation with a text AI, which remembers what's been said.
protocol TextTalk: AnyObject {
    func add(_ text: String, photos: [Data])
    /// What the tools it asked for came back with.
    func add(_ results: [(call: ToolCall, text: String)], photos: [Data])
    /// Streams the next answer. Returns the tools whose results it needs. If it throws or is cancelled,
    /// the conversation stays as it was.
    func reply(_ each: (TextPiece) -> Void) async throws -> [ToolCall]
}

enum TextPiece {
    case text(String)
    case status(String)
    case act(ToolCall)      // do this; it doesn't wait for a result
}

/// An answer from a server that isn't the one hoped for.
struct Refused: LocalizedError {
    let code: Int, body: String, words: String
    var errorDescription: String? { words }

    /// The server's own explanation, wherever this one puts it.
    static func reason(_ body: String) -> String {
        guard let json = JSON.object(body) else { return "" }
        let text = [json.object("error")?.string("message") ?? "", json.string("error"), json.string("detail"), json.string("message")].first { !$0.isEmpty } ?? ""
        return String(text.prefix(200))
    }

    /// The common ones in plain words; `who` is the service.
    static func words(_ who: String, _ code: Int, _ body: String) -> String {
        let reason = reason(body)
        switch code {
        case 401, 403: return tr("\(who) didn't accept the key", "\(who) hat den Schlüssel abgelehnt")
        case 404: return tr("\(who) doesn't know this model or address", "\(who) kennt dieses Modell oder diese Adresse nicht") + (reason.isEmpty ? "" : ": \(reason)")
        case 429: return tr("Too many requests to \(who) for now, or its allowance is used up", "Zu viele Anfragen an \(who), oder das Kontingent ist aufgebraucht")
        case 500...: return tr("\(who) had a problem (\(code)); try again in a moment", "\(who) hatte ein Problem (\(code)); versuch es gleich noch einmal")
        default: return "\(who): " + (reason.isEmpty ? tr("error \(code)", "Fehler \(code)") : reason)
        }
    }
}

enum Wire {
    static func post(_ url: URL, _ headers: [String: String], _ body: [String: Any]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = JSON.data(body)
        return request
    }

    /// Reads a streamed answer line by line. A busy server or a missed connection gets one more try,
    /// which is safe because nothing has been said yet.
    static func lines(_ request: URLRequest, words: (Int, String) -> String, each: (String) throws -> Void) async throws {
        for attempt in 0... {
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 {
                    for try await line in bytes.lines { try each(line) }
                    return
                }
                var body = ""
                for try await line in bytes.lines { body += line; if body.count > 4000 { break } }
                guard attempt == 0, [500, 502, 503, 529].contains(code) else { throw Refused(code: code, body: body, words: words(code, body)) }
            } catch let error as URLError where attempt == 0 && [.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet].contains(error.code) {}
            try await Task.sleep(for: .seconds(1))
        }
    }

    static func get(_ url: URL, _ headers: [String: String], words: (Int, String) -> String) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 20)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = String(decoding: data.prefix(4000), as: UTF8.self)
        guard code == 200 else { throw Refused(code: code, body: body, words: words(code, body)) }
        guard let json = JSON.object(data) else { throw OrbitError(tr("An odd answer came back", "Es kam eine unverständliche Antwort zurück")) }
        return json
    }

    /// The JSON in a "data:" line of a stream, or nil.
    static func event(_ line: String) -> [String: Any]? {
        line.hasPrefix("data:") ? JSON.object(String(line.dropFirst(5))) : nil
    }
}

extension ToolSpec {
    var schema: [String: Any] { ["type": "object", "properties": inputs, "required": required] }

    /// For AIs that can call tools themselves.
    static let spoken = "\n\nYou live in an iPhone on their desk (and may sit on a moving neck), and your tools act on it. Everything you write is read aloud, so write plain spoken "
        + "sentences: no lists, headings, links, emojis or stage directions."
}

/// Talking through any text AI: this iPhone understands your speech, the AI thinks, and a voice of your choice speaks.
final class TextBrain: Brain {
    var onEvent: (BrainEvent) -> Void = { _ in }
    private(set) var working = false
    private let settings: Settings
    private let ai: any TextAI
    private let voices: Voices
    private let audio: AudioHub
    private let ear = SpeechEar()

    private var talk: (any TextTalk)?
    private var words = "", changedAt = 0.0
    private var listening: Task<Void, Never>?
    private var answering: Task<Void, Never>?
    private var owed: [(call: ToolCall, text: String?)] = []     // tools whose results it waits for
    private var talkOn = false                                   // one of them needs a spoken reaction
    private var pictures: [Data] = []
    private var rounds = 0
    private var saying = "", cutOff = ""

    init(_ ai: any TextAI, settings: Settings, voices: Voices, audio: AudioHub) {
        self.ai = ai
        self.settings = settings
        self.voices = voices
        self.audio = audio
    }

    var problem: String? { ai.problem ?? SpeechEar.problem(SpeechEar.locale(settings)) }

    func open(_ brief: Brief) {
        talk = ai.talk(brief)
        ear.onWords = { [weak self] words, done in self?.heard(words, done) }
        ear.onProblem = { [weak self] why in self?.onEvent(.closed(why, retry: false, offline: false)) }
        ear.start(SpeechEar.locale(settings), hints: [settings.name, settings.novaName, settings.userName].filter { !$0.isEmpty })
        listening = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self else { return }
                // Finished talking: the words haven't changed for a moment
                if !words.isEmpty, uptime() - changedAt > 0.9 { submit() }
            }
        }
        onEvent(.ready)
    }

    func hear(_ samples: [Int16]) { ear.hear(samples) }

    private func heard(_ new: String, _ done: Bool) {
        // The end of its own voice, picked up by the microphone
        if audio.isSpeaking && Self.plain(saying).contains(Self.plain(new)) { return }
        if new != words { words = new; changedAt = uptime() }
        // Talking over it: two clear words, so a cough doesn't stop it
        if audio.isSpeaking, new.split(separator: " ").count >= 2 { stopAnswer(); onEvent(.interrupted) }
        if done { submit() }
    }

    private static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    private func submit() {
        let said = words
        words = ""
        ear.restart()
        guard !said.isEmpty else { return }
        onEvent(.heard(said))
        tell(said)
    }

    func tell(_ text: String) {
        stopAnswer()
        rounds = 0
        talk?.add(cutOff.isEmpty ? text : "(They interrupted you while you were saying: \"…\(cutOff.suffix(200))\")\n\(text)", photos: [])
        cutOff = ""
        think()
    }

    func show(_ jpeg: Data, caption: String) { pictures.append(jpeg) }

    func answer(_ call: ToolCall, _ result: String, silent: Bool) {
        guard let i = owed.firstIndex(where: { $0.call.id == call.id && $0.text == nil }) else { return }
        owed[i].text = result
        if !silent { talkOn = true }
        guard owed.allSatisfy({ $0.text != nil }) else { return }
        talk?.add(owed.map { ($0.call, $0.text ?? "") }, photos: pictures)
        owed = []
        pictures = []
        rounds += 1
        // It has said its piece and only pulled a face: nothing more to ask it. Nor when it's going round in circles.
        guard talkOn || saying.isEmpty, rounds <= 6 else { working = false; onEvent(.turnDone); return }
        think()
    }

    private func stopAnswer() {
        if working || audio.isSpeaking, !saying.isEmpty { cutOff = saying.trimmingCharacters(in: .whitespaces) }
        answering?.cancel()
        answering = nil
        // Every tool it called has to be answered before anything else can be said
        if !owed.isEmpty { talk?.add(owed.map { ($0.call, $0.text ?? "(interrupted)") }, photos: []) }
        owed = []
        pictures = []
        working = false
        saying = ""
    }

    func hush() { stopAnswer(); words = "" }

    func close() {
        listening?.cancel()
        stopAnswer()
        ear.stop()
        onEvent = { _ in }
    }

    private func think() {
        guard let talk else { return }
        working = true
        answering = Task { [weak self] in await self?.answer(from: talk) }
    }

    private func answer(from talk: any TextTalk) async {
        var sentences = Sentences()
        let (queue, line) = AsyncStream.makeStream(of: String.self)
        // Speaks sentence by sentence while the next ones arrive
        let speaking = Task {
            for await sentence in queue {
                guard !Task.isCancelled else { return }
                saying += " " + sentence
                onEvent(.said(sentence + " "))
                await voices.speak(sentence, gemini: false) { pcm in if !Task.isCancelled { self.onEvent(.audio(pcm)) } }
            }
        }
        func say(_ list: [String]) { for s in list.map(Sentences.plain) where !s.isEmpty { line.yield(s) } }
        saying = ""
        talkOn = false
        do {
            let asked = try await withTaskCancellationHandler {
                try await talk.reply { piece in
                    switch piece {
                    case .status(let text): onEvent(.status(text))
                    case .text(let text): say(sentences.take(text))
                    case .act(let call): onEvent(.tools([call]))
                    }
                }
            } onCancel: { speaking.cancel() }
            // From here on its tool calls are part of the conversation, so an interruption has to answer them
            guard !Task.isCancelled else {
                if !asked.isEmpty { talk.add(asked.map { ($0, "(interrupted)") }, photos: []) }
                return
            }
            owed = asked.map { ($0, nil) }
            if let last = sentences.rest() { say([last]) }
            line.finish()
            await speaking.value
            guard !Task.isCancelled else { return }
            if asked.isEmpty {
                working = false
                onEvent(.turnDone)
            } else {
                onEvent(.tools(asked))
            }
        } catch {
            line.finish()
            speaking.cancel()
            guard !Task.isCancelled else { return }
            working = false
            let offline = (error as? URLError).map { [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost].contains($0.code) } ?? false
            onEvent(.closed(error.localizedDescription, retry: false, offline: offline))
        }
    }
}
