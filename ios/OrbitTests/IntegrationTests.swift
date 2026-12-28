import AVFoundation
import Foundation
import Testing
@testable import Orbit

private nonisolated let folder = ProcessInfo.processInfo.environment["ORBIT_INTEGRATION"]

/// Whole conversations over real sockets. Only run by Tools/integration_tests.sh, which starts the servers.
@MainActor @Suite(.serialized, .enabled(if: folder != nil), .timeLimit(.minutes(1))) struct IntegrationTests {
    // MARK: The real Orbit Desk

    @Test func pairsWithOrbitDeskAndHearsNews() async throws {
        let s = freshSettings(), desk = DeskLink(settings: s)
        s.deskAddress = "127.0.0.1:47990"
        await #expect(throws: (any Error).self) { try await desk.pair(code: "000000") }
        #expect(!desk.paired)
        #expect(try await desk.pair(code: "123456") == "Test-Mac")
        defer { desk.stop() }
        #expect(try await desk.test() == "Test-Mac")
        #expect(try await desk.screenshot() == Data([0xff, 0xd8]) + Data("pretend picture".utf8))

        var got: [AgentEvent] = []
        desk.onNews = { got += $0 }
        #expect(await eventually { desk.connected })
        // The way Claude Code, Codex and Cursor reach Orbit Desk: a local request on the computer
        var request = URLRequest(url: URL(string: "http://127.0.0.1:47990/agent/notify")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Orbit-Agent")
        request.httpBody = JSON.data(["kind": "needs_input", "message": "Which database?", "source": "Claude Code"])
        let (answer, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200, "\(String(decoding: answer, as: UTF8.self))")
        #expect(await eventually { !got.isEmpty })
        #expect(got.first?.source == "Claude Code" && got.first?.kind == "needs_input" && got.first?.message == "Which database?")
    }

    // MARK: NOVA

    @Test func novaThinksActsAndSpeaks() async throws {
        let s = freshSettings(), audio = AudioHub(settings: s), voices = Voices(settings: s, audio: audio)
        s.language = "de"; s.novaAddress = "127.0.0.1:47991"; s.novaToken = "wrong"
        let server = NovaServer(settings: s)
        await #expect(throws: (any Error).self) { try await server.test() }
        s.novaToken = "test-key"
        #expect(try await server.test() == "Hermes")

        let brain = TextBrain(server, settings: s, voices: voices, audio: audio)
        var said = "", tools: [String] = [], finished = false, sound = 0, status = ""
        brain.onEvent = { event in
            switch event {
            case .said(let text): said += text
            case .audio(let pcm): sound += pcm.count
            case .status(let text): status = text
            case .turnDone: finished = true
            // The simulator can't be given speech recognition beforehand; this test types instead of talking
            case .closed(let why, _, _): if SpeechEar.allowed || !why.contains("Speech recognition") { Issue.record("closed: \(why)") }
            case .tools(let calls):
                tools += calls.map(\.name)
                for call in calls where call.name == "now_playing" { brain.answer(call, "Clair de Lune", silent: false) }
            default: break
            }
        }
        brain.open(Brief(instructions: "Test", tools: [ToolSpec(name: "express", about: "x"), ToolSpec(name: "now_playing", about: "x", waits: true)]))
        brain.tell("Was läuft?")
        #expect(await eventually(30) { finished })
        brain.close()
        #expect(tools == ["express", "now_playing"])
        #expect(said.contains("Mal sehen.") && said.contains("Es läuft gerade Clair de Lune.") && !said.contains("[["))
        #expect(status == "NOVA: calendar…")
        #expect(sound > 24_000, "spoken bytes: \(sound)")   // at least half a second of voice
    }

    // MARK: The other text AIs

    /// The same little conversation with each: it calls two tools, hears back from them, and says so.
    /// The pretend servers check every request against the published format.
    @Test(arguments: [ProviderKind.claude, .chatGPT, .nvidia, .ollama]) func thinksActsAndSpeaks(kind: ProviderKind) async throws {
        let s = freshSettings(), audio = AudioHub(settings: s), voices = Voices(settings: s, audio: audio)
        let here = URL(string: "http://127.0.0.1:47993/")!
        s.language = "de"
        s.claudeKey = "wrong"; s.nvidiaKey = "wrong"; s.ollamaAddress = "127.0.0.1:47993"; s.ollamaKey = "wrong"
        let login = ChatGPTLogin(settings: s, base: here.appending(path: "openai/"))
        let ai: any ModelAI = switch kind {
        case .claude: ClaudeAI(settings: s, base: here.appending(path: "claude/v1/"))
        case .chatGPT: ChatGPTAI(settings: s, login: login, base: here.appending(path: "openai/v1/"))
        case .nvidia: NvidiaAI(settings: s, base: here.appending(path: "nvidia/v1/"))
        default: OllamaAI(settings: s)
        }
        await #expect(throws: (any Error).self) { try await ai.test() }
        s.claudeKey = "test-key"; s.nvidiaKey = "test-key"; s.ollamaKey = "test-key"
        if kind == .chatGPT {
            // What the browser would do: OpenAI's page sends it back to the doorway on this iPhone
            let door = try Doorway()
            defer { door.close() }
            var attempt = ChatGPTLogin.Attempt()
            attempt.redirect = "http://127.0.0.1:\(try await door.open())/auth/callback"
            var answer: [String: String] = [:]
            door.onAnswer = { answer = $0 }
            _ = try await URLSession.shared.data(from: login.page(attempt))
            #expect(await eventually { !answer.isEmpty })
            var forged = answer
            forged["state"] = "someone else's"
            await #expect(throws: (any Error).self) { try await login.finish(attempt, forged) }
            try await login.finish(attempt, answer)
            #expect(login.account?.email == "me@example.com" && login.account?.usable == true)
            #expect(ChatGPTLogin(settings: s).account == login.account)   // still there after a restart
            #expect(try await login.access(fresh: true) == "access-2")
        }
        #expect(try await ai.models().map(\.id).contains("tool-model"))
        s.claudeModel = "tool-model"; s.nvidiaModel = "tool-model"
        _ = try await ai.test()

        let brain = TextBrain(ai, settings: s, voices: voices, audio: audio)
        var said = "", tools: [String] = [], turns = 0, sound = 0, asked: [String: Any] = [:]
        brain.onEvent = { event in
            switch event {
            case .said(let text): said += text
            case .audio(let pcm): sound += pcm.count
            case .turnDone: turns += 1
            case .closed(let why, _, _): if SpeechEar.allowed || !why.contains("Speech recognition") { Issue.record("closed: \(why)") }
            case .tools(let calls):
                tools += calls.map(\.name)
                for call in calls {
                    if call.name == "look" { asked = call.args; brain.show(Data([0xff, 0xd8]), caption: "") }
                    brain.answer(call, call.name == "look" ? "Clair de Lune" : "ok", silent: call.name == "express")
                }
            default: break
            }
        }
        brain.open(Brief(instructions: "Test", tools: [ToolSpec(name: "express", about: "x"), ToolSpec(name: "look", about: "x", inputs: ["where": ["type": "string"]], waits: true)], webSearch: ai.searches))
        brain.tell("Was läuft?")
        #expect(await eventually(30) { turns == 1 })
        #expect(tools == ["express", "look"] && asked.string("where") == "down")
        #expect(said.contains("Es läuft gerade Clair de Lune.") && sound > 24_000, "\(said) \(sound)")
        // Only a face pulled along the way: the turn ends without asking again
        tools = []; said = ""
        brain.tell("Lächle mal")
        #expect(await eventually(30) { turns == 2 })
        #expect(tools == ["express"] && said.contains("Gern."))
        brain.tell("Danke")   // the smile's result has to be in there, before the thanks
        #expect(await eventually(30) { turns == 3 })
        brain.close()
        if kind == .chatGPT { #expect(await login.signOut()); #expect(ai.problem != nil && login.account?.clientId == "oaiapp_test") }
    }

    // MARK: Gemini Live

    @Test func geminiConversation() async throws {
        let s = freshSettings(), audio = AudioHub(settings: s), memory = MemoryStore(inMemory: true)
        s.geminiKey = "test-key"; s.convoLogOn = true; s.diaryOn = false
        let talk = Conversation(settings: s, audio: audio, memory: memory)
        var made = 0
        talk.makeBrain = { made += 1; return GeminiLive(settings: s, address: URL(string: "ws://127.0.0.1:47992")!) }
        talk.makeBrief = { _ in Brief(instructions: "Test", tools: [ToolSpec(name: "now_playing", about: "What's playing")], webSearch: true) }
        talk.onTools = { calls, brain in for call in calls { brain.answer(call, "Clair de Lune", silent: false) } }
        talk.start()
        #expect(talk.active)
        // Talking before it's connected mustn't be lost
        for _ in 0..<10 { talk.hear([Int16](repeating: 8000, count: 800)) }
        #expect(await eventually { talk.caption.contains("Back again.") })   // after "goAway", over a new connection
        #expect(made == 1)
        talk.stop()
        #expect(!talk.active)
        let log = try #require(memory.talks().first)
        #expect(log.map(\.text).contains("What's playing?"))
        #expect(log.contains { $0.text.contains("It's Clair de Lune") })
    }

    @Test func aWrongGeminiKeyIsExplained() async {
        let s = freshSettings()
        s.geminiKey = "nonsense"
        let talk = Conversation(settings: s, audio: AudioHub(settings: s), memory: MemoryStore(inMemory: true))
        talk.makeBrain = { GeminiLive(settings: s, address: URL(string: "ws://127.0.0.1:47992")!) }
        talk.start()
        #expect(await eventually { talk.status.contains("key") })
        #expect(!talk.active)
    }

    // MARK: Its ear and its web server

    @Test(arguments: [("orbit", true), ("orby", true), ("other", false)]) func hearsItsName(word: String, expected: Bool) throws {
        let file = try AVAudioFile(forReading: URL(filePath: folder!).appending(path: word + ".wav"), commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        var samples = [Int16](repeating: 0, count: 32_000)
        samples += UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength))
        samples += [Int16](repeating: 0, count: 16_000)
        let heard = Shared(0)
        let ear = try WakeEar(onMaybe: {}, onHeard: { heard.change { $0 += 1 } })
        var best = 0.0
        for (i, start) in stride(from: 0, to: samples.count - 800, by: 800).enumerated() {
            best = max(best, ear.listen(Array(samples[start..<start + 800]), now: 100 + Double(i) * 0.05) ?? 0)
        }
        #expect((heard.value > 0) == expected, "best score \(best)")
    }

    private func post(_ request: URLRequest) async throws -> Int? { (try await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode }

    @Test func aScriptReachesTheWebhook() async throws {
        let s = freshSettings(), hook = Webhook(settings: s)
        s.webhookOn = true
        var got: [AgentEvent] = []
        hook.onNews = { got.append($0); return true }
        hook.start()
        defer { hook.stop() }
        #expect(await eventually { hook.running })
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(Webhook.port)/notify")!)
        request.httpMethod = "POST"
        request.httpBody = JSON.data(["kind": "test_failed", "source": "CI", "message": "LoginTests"])
        #expect(try await post(request) == 401)
        request.setValue("Bearer \(s.webhookToken)", forHTTPHeaderField: "Authorization")
        #expect(try await post(request) == 200)
        #expect(got.map(\.kind) == ["test_failed"])
    }
}
