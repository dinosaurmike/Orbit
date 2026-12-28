import CryptoKit
import Foundation
import Testing
@testable import Orbit

@MainActor struct AgentNewsTests {
    private func event(_ kind: String, _ message: String = "", _ source: String = "Codex", id: String = UUID().uuidString) -> AgentEvent { AgentEvent(id: id, kind: kind, message: message, source: source) }
    private func say(_ list: [(AgentKind, String, String)], away: Bool = false, german: Bool = false) -> String { AgentNews.spoken(list.map { (kind: $0.0, source: $0.1, text: $0.2) }, away: away, german: german) }

    @Test func oneThingSaysWhoAndWhat() {
        #expect(say([(.done, "Codex", "All 42 tests pass.")]) == "Codex is done: All 42 tests pass.")
        #expect(say([(.needsInput, "Cursor", "Which database?")]) == "Cursor needs you: Which database?")
        #expect(say([(.done, "Codex", "Tests pass")]) == "Codex is done: Tests pass.")
        #expect(say([(.failed, "", "")]) == "Your agent hit a problem.")
        #expect(say([(.done, "Hermes", "")], away: true) == "While you were away: Hermes is done.")
        #expect(say([(.testFailed, "CI", "LoginTests")], german: true) == "Bei CI ist ein Test fehlgeschlagen: LoginTests.")
    }

    @Test func whatNeedsYouComesFirst() {
        let said = say([(.done, "Codex", "Refactor finished"), (.info, "Script", "FYI"), (.needsInput, "Cursor", "Pick a name"), (.failed, "CI", "Deploy failed")], away: true)
        #expect(said == "While you were away: Cursor needs you: Pick a name. CI hit a problem. Codex is done. And 1 more.")
    }

    @Test func repeatsAreDroppedButLaterOnesCount() {
        let news = AgentNews(memory: MemoryStore(inMemory: true)), start = Date.now
        #expect(news.add(event("done", "Build ok", id: "a"), now: start) != nil)
        #expect(news.add(event("done", "Build ok", id: "a"), now: start) == nil)                                  // the same event
        #expect(news.add(event("finished", "build OK!", id: "b"), now: start.addingTimeInterval(60)) == nil)      // the same words
        #expect(news.add(event("done", "Build ok", id: "c"), now: start.addingTimeInterval(700)) != nil)          // a new build
        #expect(news.add(event("banana"), now: start) == nil)
    }

    @Test func survivesARestart() {
        let memory = MemoryStore(inMemory: true)
        AgentNews(memory: memory).add(event("needs_input", "Which one?"))
        let again = AgentNews(memory: memory)
        #expect(again.needsYou && again.waiting.count == 1)
        again.told(again.waiting)
        #expect(!again.needsYou && AgentNews(memory: memory).waiting.isEmpty)
    }

    @Test func finishingSettlesItsQuestion() {
        let news = AgentNews(memory: MemoryStore(inMemory: true))
        news.add(event("needs_input", "Which one?")); news.add(event("needs_input", "And you?", "Cursor")); news.add(event("done", "Shipped"))
        #expect(news.waiting.map(\.source) == ["Cursor", "Codex"])
        #expect(news.waiting.map(\.kind) == ["needs_input", "done"])
    }

    @Test func keepsAtMostTwentyAndNeverDropsTheUrgent() {
        let news = AgentNews(memory: MemoryStore(inMemory: true))
        news.add(event("needs_input", "Important"))
        for i in 0..<25 { news.add(event("info", "note \(i)")) }
        #expect(news.waiting.count == 20 && news.waiting[0].text == "Important")
    }
}

@MainActor struct DeskCryptoTests {
    private func unhex(_ s: String) -> Data { Data(stride(from: 0, to: s.count, by: 2).map { i in UInt8(s.dropFirst(i).prefix(2), radix: 16)! }) }

    @Test func hkdfMatchesTheStandard() {   // RFC 5869, test cases 1 and 3
        let key = unhex(String(repeating: "0b", count: 22))
        #expect(DeskCrypto.hex(DeskCrypto.hkdf(key, salt: unhex("000102030405060708090a0b0c"), info: unhex("f0f1f2f3f4f5f6f7f8f9"), length: 42))
            == "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")
        #expect(DeskCrypto.hex(DeskCrypto.hkdf(key, salt: nil, info: Data(), length: 42)) == "8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8")
    }
    @Test func bothSidesGetTheSameSecret() throws {
        let a = P256.KeyAgreement.PrivateKey(), b = P256.KeyAgreement.PrivateKey()
        #expect(try DeskCrypto.sharedSecret(a, b.publicKey.x963Representation) == DeskCrypto.sharedSecret(b, a.publicKey.x963Representation))
        #expect(throws: (any Error).self) { try DeskCrypto.sharedSecret(a, Data([4]) + Data(count: 63) + Data([1])) }   // not on the curve
    }
    @Test func transcriptPutsLengthsFirst() {
        #expect(DeskCrypto.hex(DeskCrypto.transcript(unhex("abcd"), Data(), Data([1]))) == "00000002abcd000000000000000101")
        #expect(DeskCrypto.transcript(unhex("abcd"), unhex("ef")) != DeskCrypto.transcript(unhex("ab"), unhex("cdef")))
    }
    @Test func onlyTheRightKeyAndRequestOpenIt() throws {
        let key = DeskCrypto.random(32), sealed = try DeskCrypto.seal(key, Data("a picture".utf8), aad: Data("sig-1".utf8))
        #expect(try DeskCrypto.open(key, sealed, aad: Data("sig-1".utf8)) == Data("a picture".utf8))
        #expect(throws: (any Error).self) { try DeskCrypto.open(key, sealed, aad: Data("sig-2".utf8)) }
        #expect(throws: (any Error).self) { try DeskCrypto.open(DeskCrypto.random(32), sealed, aad: Data("sig-1".utf8)) }
        var changed = sealed; changed[20] ^= 1
        #expect(throws: (any Error).self) { try DeskCrypto.open(key, changed, aad: Data("sig-1".utf8)) }
    }
}

@MainActor @Suite(.serialized) struct WebhookTests {
    private func request(_ body: String, token: String = "secret", method: String = "POST", path: String = "/notify", extra: String = "") -> Webhook.Request {
        Webhook.Request(Data("\(method) \(path) HTTP/1.1\r\nAuthorization: Bearer \(token)\r\n\(extra)Content-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8))!
    }
    private func hook() -> Webhook { let s = freshSettings(); s.webhookToken = "secret"; let h = Webhook(settings: s); h.onNews = { _ in true }; return h }

    @Test func takesNewsWithTheToken() {
        let hook = hook()
        var got: AgentEvent?
        hook.onNews = { got = $0; return true }
        #expect(hook.answer(request(#"{"kind":"build_done","source":"Xcode","message":"Grün ✅","id":"7"}"#)).0 == 200)
        #expect(got == AgentEvent(id: "hook:Xcode:7", kind: "build_done", message: "Grün ✅", source: "Xcode"))
    }
    @Test func refusesEverythingElse() {
        let hook = hook(), ok = #"{"message":"hi"}"#
        #expect(hook.answer(request(ok, token: "wrong")).0 == 401)
        #expect(hook.answer(request(ok, token: "")).0 == 401)
        #expect(hook.answer(request(ok, extra: "Origin: https://evil.example\r\n")).0 == 403)
        #expect(hook.answer(request(ok, method: "GET")).0 == 404)
        #expect(hook.answer(request("not json")).0 == 400)
        #expect(hook.answer(request(#"{"kind":"banana","message":"x"}"#)).0 == 400)
        #expect(hook.answer(request("{}")).0 == 400)
    }
    @Test func slowsDownAFlood() {
        let hook = hook()
        for _ in 0..<30 { _ = hook.answer(request(#"{"message":"hi"}"#), now: 100) }
        #expect(hook.answer(request(#"{"message":"hi"}"#), now: 101).0 == 429)
        #expect(hook.answer(request(#"{"message":"hi"}"#), now: 170).0 == 200)
    }
    @Test func waitsForTheWholeRequest() {
        let head = "POST /notify HTTP/1.1\r\nContent-Length: 10\r\n\r\n"
        #expect(Webhook.Request(Data((head + "12345").utf8)) == nil)
        #expect(Webhook.Request(Data((head + "1234567890").utf8))?.body.count == 10)
        #expect(Webhook.Request(Data("POST / HTTP/1.1\r\nContent-Length: -5\r\n\r\n".utf8)) == nil)
    }
}

@MainActor struct PeerTests {
    @Test func beaconsRoundTrip() {
        let text = Peers.encode(.init(id: "b", name: "Workshop", voice: "Charon", port: 47803, seesPerson: true, busy: false))
        let back = Peers.parse(text, me: "a")
        #expect(back?.name == "Workshop" && back?.voice == "Charon" && back?.port == 47803 && back?.seesPerson == true && back?.busy == false)
        #expect(Peers.parse(text, me: "b") == nil)
        #expect(Peers.parse("{not json", me: "a") == nil)
        #expect(Peers.parse(#"{"id":"x","port":0}"#, me: "a") == nil)
    }
    @Test func theOneWhoSeesYouPlaysBoth() {
        #expect(Peers.playsHere(iSee: true, theySee: false, mine: true) && Peers.playsHere(iSee: true, theySee: false, mine: false))
        #expect(!Peers.playsHere(iSee: false, theySee: true, mine: true) && !Peers.playsHere(iSee: false, theySee: true, mine: false))
        #expect(Peers.playsHere(iSee: false, theySee: false, mine: true) && !Peers.playsHere(iSee: false, theySee: false, mine: false))
    }
    @Test func sameNamesGetLabels() {
        func peer(_ id: String, _ name: String, _ voice: String, _ address: String) -> Peers.Peer { .init(id: id, name: name, voice: voice, address: address, port: 47803, seesPerson: false, busy: false, lastSeen: 1) }
        let labels = Peers.labels([peer("1", "Orbit", "Puck", "192.168.1.42"), peer("3", "Workshop", "Kore", "192.168.1.99")], own: "Orbit")
        #expect(labels == ["1": "Orbit (Puck, .42)", "3": "Workshop"])
    }
    @Test func addresses() {
        #expect(LocalNet.split("http://10.0.0.5:47800/", port: 1).map { "\($0.host) \($0.port)" } == "10.0.0.5 47800")
        #expect(LocalNet.split("studio.local", port: 47800)?.port == 47800)
        #expect(LocalNet.split("x:99999", port: 1) == nil)
        #expect(LocalNet.neighbours(of: "192.168.1.5").count == 253)
    }
}
