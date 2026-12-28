import Foundation
import Security
import Testing
@testable import Orbit

@MainActor struct NovaTests {
    @Test func addresses() {
        #expect(NovaServer.base("nova.example.com")?.absoluteString == "https://nova.example.com/v1")
        #expect(NovaServer.base(" https://nova.example.com/p/work/ ")?.absoluteString == "https://nova.example.com/p/work/v1")
        #expect(NovaServer.base("192.168.1.4:8642")?.absoluteString == "http://192.168.1.4:8642/v1")
        #expect(NovaServer.base("https://x.com/v1")?.absoluteString == "https://x.com/v1")
        #expect(NovaServer.base("ftp://x.com") == nil && NovaServer.base("") == nil)
    }
    @Test func aKeyOnlyTravelsEncryptedOrAtHome() {
        let s = freshSettings(), server = NovaServer(settings: s)
        s.novaToken = "k"
        s.novaAddress = "http://nova.example.com"; #expect(server.problem != nil)
        s.novaAddress = "https://nova.example.com"; #expect(server.problem == nil)
        for home in ["http://192.168.0.2:8642", "http://100.100.3.4:8642", "http://mac.local:8642"] { s.novaAddress = home; #expect(server.problem == nil, "\(home)") }
        s.novaAddress = "http://100.200.3.4"; #expect(server.problem != nil)
        s.novaAddress = "http://192.168.0.2.evil.com"; #expect(server.problem != nil)
    }
    /// Tags come out of the text however the stream is cut up.
    @Test(arguments: [1, 2, 3, 7, 500]) func tagsAreTakenOut(size: Int) {
        let text = #"Sure! [[set_reminder {"what":"tea ]] now","in_minutes":5}]]Done. [1] a [b] [[now_playing]] bye [[broken {]] end"#
        var reader = TagReader(), spoken = "", rest = Substring(text)
        while !rest.isEmpty { spoken += reader.take(String(rest.prefix(size))); rest = rest.dropFirst(size) }
        #expect(spoken == "Sure! Done. [1] a [b]  bye  end")
        #expect(reader.calls.map(\.name) == ["set_reminder", "now_playing"])
        #expect(reader.calls.first?.args.string("what") == "tea ]] now" && reader.calls.first?.args.number("in_minutes") == 5)
    }
    @Test func sentencesComeOutWhole() {
        var s = Sentences()
        #expect(s.take("Das ist z. B. ein Satz mit Dr. ") == [])
        #expect(s.take("Meier. Und noch") == ["Das ist z. B. ein Satz mit Dr. Meier."])
        #expect(s.rest() == "Und noch" && s.rest() == nil)
        #expect(Sentences.plain("**Hi** [there](https://x.y) `code`") == "Hi there code")
    }
    @Test func readsTheStream() {
        var event = ""
        guard case .text(let words)? = NovaServer.read(#"data: {"choices":[{"delta":{"content":" Hi"}}]}"#, event: &event) else { Issue.record("no text"); return }
        #expect(words == " Hi")
        #expect(NovaServer.read("event: hermes.tool.progress", event: &event) == nil)
        guard case .tool(let name)? = NovaServer.read(#"data: {"tool":"calendar"}"#, event: &event) else { Issue.record("no tool"); return }
        #expect(name == "calendar" && event.isEmpty)
        #expect(NovaServer.read("data: [DONE]", event: &event) == nil)
    }
}

@MainActor struct GeminiTests {
    @Test func picksAUsefulTextModel() {
        #expect(GeminiText.pick(["models/gemini-2.5-flash", "models/gemini-3-flash", "models/gemini-3.5-flash-image", "models/gemini-3.5-flash-lite", "models/gemini-4-flash-live"]) == "models/gemini-3-flash")
        #expect(GeminiText.pick(["models/embedding-001"]) == nil)
    }
    @Test func explainsProblemsInWords() {
        #expect(GeminiLive.friendly(1007, "API key not valid", offline: false).contains("key"))
        #expect(GeminiLive.friendly(429, "", offline: false).contains("allowance"))
        #expect(GeminiLive.friendly(0, "", offline: true).contains("Offline"))
    }
    @Test func diaryLines() {
        #expect(Conversation.diaryLine("\n \"Talked about the garden\" \nmore") == "Talked about the garden")
        #expect(Conversation.diaryLine("SKIP") == nil && Conversation.diaryLine("") == nil)
    }
}

@MainActor struct EarTests {
    @Test func ownPhrasesNeedWholeWords() {
        #expect(SpeechEar.hears("hey nova, computer", in: "also ich sage Hey Nova"))
        #expect(!SpeechEar.hears("nova", in: "das ist innovativ"))
        #expect(!SpeechEar.hears("", in: "anything"))
        #expect(SpeechEar.hears("Käfer", in: "hallo kafer"))
    }
    @Test func trainingFindsYourLevel() {
        #expect(VoiceTraining.personal([]) == 0.5)
        #expect(VoiceTraining.personal(Array(repeating: 0.95, count: 10)) == 0.5)       // never stricter than usual
        #expect(VoiceTraining.personal(Array(repeating: 0.1, count: 10)) == 0.3)        // never below the safe floor
        #expect(abs(VoiceTraining.personal([0.2, 0.3, 0.5, 0.5, 0.6, 0.6, 0.6, 0.6, 0.7, 0.7]) - 0.4) < 1e-9)
    }
    @Test func aTakeIsAWordNotAClick() {
        let t = VoiceTraining()
        t.feed(level: 0, score: 0)
        func say(_ pieces: Int, _ score: Double) {
            for _ in 0..<pieces { t.feed(level: 0.5, score: nil) }
            t.feed(level: 0, score: score); t.feed(level: 0, score: 0.01)
            for _ in 0..<12 { t.feed(level: 0, score: nil) }
        }
        say(1, 0.9); #expect(t.scores.isEmpty)
        for _ in 0..<10 { say(8, 0.45) }
        #expect(t.done && t.scores.allSatisfy { $0 == 0.45 } && abs(t.threshold - 0.36) < 1e-9)
    }

    private nonisolated final class Clock: @unchecked Sendable { var now = 1000.0 }
    private func listen(_ seconds: Int, _ sample: (Int) -> Double) -> (MusicSense, Double) {
        let clock = Clock(), sense = MusicSense { clock.now }
        var i = 0
        for _ in 0..<seconds * 20 {
            sense.listen((0..<800).map { _ in defer { i += 1 }; return Int16(sample(i).clamped(to: -32768...32767)) })
            clock.now += 0.05
        }
        return (sense, clock.now)
    }
    private func music(_ bpm: Int) -> (Int) -> Double {
        let beat = 16_000 * 60 / bpm
        return { i in
            let at = i % beat
            return 3000 * sin(2 * .pi * 220 * Double(i) / 16_000) + (at < 640 ? (i % 2 == 0 ? 15_000 : -15_000) * (1 - Double(at) / 640) : 0)
        }
    }
    @Test(arguments: [90, 120, 150]) func findsTheBeat(bpm: Int) {
        let (sense, now) = listen(12, music(bpm))
        #expect(sense.playing && abs(sense.bpm - Double(bpm)) < 4)
        for i in 0..<100 { #expect((-1...1).contains(sense.sway(now + Double(i) / 50))) }
    }
    @Test func silenceIsNotMusicAndMusicNeedsAMoment() {
        #expect(!listen(12) { _ in 0 }.0.playing)
        #expect(!listen(5, music(120)).0.playing)
    }
}

@MainActor struct ProviderTests {
    @Test func ollamaAddresses() {
        #expect(OllamaAI.base("192.168.1.5")?.absoluteString == "http://192.168.1.5:11434/api/")
        #expect(OllamaAI.base("mac.local:9000/")?.absoluteString == "http://mac.local:9000/api/")
        #expect(OllamaAI.base("https://ollama.com/v1")?.absoluteString == "https://ollama.com/api/")
        #expect(OllamaAI.base("") == nil && OllamaAI.base("ftp://x.com") == nil)
        let s = freshSettings(), ai = OllamaAI(settings: s)
        s.ollamaAddress = "http://example.com"; #expect(ai.problem != nil)
        s.ollamaAddress = "https://ollama.com"; #expect(ai.problem != nil)
        s.ollamaKey = "k"; #expect(ai.problem == nil)
    }
    @Test func everyProviderSaysWhatItNeeds() {
        let s = freshSettings(), c = Companion(settings: s, memory: MemoryStore(inMemory: true))
        for kind in ProviderKind.allCases { s.provider = kind.rawValue; #expect(c.aiProblem != nil, "\(kind)"); #expect((c.textAI == nil) == kind.isLive) }
        s.provider = ProviderKind.claude.rawValue; s.claudeKey = "k"; #expect(c.aiProblem == nil)
        s.provider = "something old"; #expect(s.providerKind == .gemini)
    }
    /// Another model took over halfway: the first one's private notes and calls mustn't be sent back.
    @Test func claudeTurnsSurviveAHandover() throws {
        var r = ClaudeAI.Reader()
        func start(_ i: Int, _ block: [String: Any]) throws { _ = try r.take(["type": "content_block_start", "index": i, "content_block": block]) }
        try start(0, ["type": "thinking", "thinking": "", "signature": ""])
        _ = try r.take(["type": "content_block_delta", "index": 0, "delta": ["type": "signature_delta", "signature": "abc"]])
        #expect(r.forHistory.first?["signature"] as? String == "abc")
        try start(1, ["type": "text", "text": "Hi"])
        try start(2, ["type": "server_tool_use", "id": "a", "name": "web_search", "input": [String: Any]()])
        try start(3, ["type": "web_search_tool_result", "tool_use_id": "a", "content": [Any]()])
        try start(4, ["type": "tool_use", "id": "b", "name": "look", "input": [String: Any]()])
        try start(5, ["type": "fallback"])
        try start(6, ["type": "text", "text": ""])
        try start(7, ["type": "tool_use", "id": "c", "name": "look", "input": [String: Any]()])
        _ = try r.take(["type": "message_delta", "delta": ["stop_reason": "tool_use"]])
        #expect(r.forHistory.map { $0.string("type") } == ["text", "server_tool_use", "web_search_tool_result", "fallback", "tool_use"])
        #expect(r.forHistory.last?.string("id") == "c")
        #expect(throws: (any Error).self) { try r.take(["type": "error", "error": ["type": "overloaded_error"]]) }
    }
    @Test func nvidiaToolCallsArriveInPieces() throws {
        var r = NvidiaAI.Reader()
        func piece(_ tool: [String: Any]) throws { _ = try r.take(["choices": [["delta": ["tool_calls": [tool]]] as [String: Any]]]) }
        try piece(["index": 0, "id": "x", "function": ["name": "look", "arguments": "{\"whe"]])
        try piece(["index": 0, "function": ["arguments": "re\":\"down\"}"]])
        #expect(!r.finished && r.calls.first?.id == "x" && r.calls.first?.args.string("where") == "down")
        #expect(NvidiaAI.chats("z-ai/glm-5.3-flash") && !NvidiaAI.chats("nvidia/nemotron-3.5-embed-1b"))
    }
    @Test func problemsAreExplained() {
        #expect(ClaudeAI.words(400, #"{"error":{"message":"Your credit balance is too low to access the Anthropic API."}}"#).contains("claude.ai"))
        #expect(ChatGPTAI.words(429, #"{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}"#).contains("chatgpt.com/settings/usage"))
        #expect(Refused.words("X", 400, #"{"detail":"no such thing"}"#) == "X: no such thing")
    }
    /// Only a token really signed by OpenAI, for this sign-in, counts.
    @Test func idTokensAreChecked() throws {
        let make: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        let secret = try #require(SecKeyCreateRandomKey(make as CFDictionary, nil)), open = try #require(SecKeyCopyPublicKey(secret))
        let der = try #require(SecKeyCopyExternalRepresentation(open, nil) as Data?)   // SEQUENCE { INTEGER n (257 bytes), INTEGER e }
        let keys: [[String: Any]] = [["kty": "RSA", "kid": "1", "n": ChatGPTLogin.base64url(der.subdata(in: 9..<265)), "e": "AQAB"]]
        func token(_ change: [String: Any] = [:]) throws -> String {
            let body: [String: Any] = ["iss": "https://auth.openai.com", "aud": "me", "nonce": "n", "sub": "you", "exp": Date.now.timeIntervalSince1970 + 60].merging(change) { $1 }
            let text = ChatGPTLogin.base64url(JSON.data(["alg": "RS256", "kid": "1"])) + "." + ChatGPTLogin.base64url(JSON.data(body))
            let signature = try #require(SecKeyCreateSignature(secret, .rsaSignatureMessagePKCS1v15SHA256, Data(text.utf8) as CFData, nil) as Data?)
            return text + "." + ChatGPTLogin.base64url(signature)
        }
        func ok(_ t: String) -> Bool { (try? ChatGPTLogin.check(t, keys: keys, audience: "me", nonce: "n"))?.string("sub") == "you" }
        #expect(ok(try token()))
        for bad in [["aud": "other"], ["nonce": "old"], ["iss": "https://evil.example"], ["exp": 1000], ["sub": ""]] as [[String: Any]] { #expect(!ok(try token(bad)), "\(bad)") }
        let good = try token().split(separator: "."), other = try token(["sub": "you", "x": 1]).split(separator: ".")
        #expect(!ok("\(good[0]).\(other[1]).\(good[2])") && !ok("a.b.c") && !ok(""))
    }
}
