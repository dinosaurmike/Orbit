import Foundation
import Network
import Observation

/// Other Orbits on the same Wi-Fi: short, turn-taking banter, compatible with the Android app. Whichever
/// one sees you plays both voices. iOS can't broadcast, so this one asks around the network instead and then
/// keeps in touch with the ones it found.
@Observable final class Peers {
    static let discoveryPort: UInt16 = 47802, port: UInt16 = 47803
    static let maxTurns = 4, stale = 15.0, minGap = 15.0

    struct Beacon: Equatable, Sendable { var id: String; var name: String; var voice: String; var port: Int; var seesPerson: Bool; var busy: Bool }
    struct Peer: Equatable, Identifiable, Sendable {
        var id: String; var name: String; var voice: String; var address: String; var port: Int; var seesPerson: Bool; var busy: Bool; var lastSeen: Double
    }

    private(set) var status = ""
    private(set) var nearby: [Peer] = []
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored var seesPerson: () -> Bool = { false }
    @ObservationIgnored var isBusy: () -> Bool = { false }
    @ObservationIgnored var ask: (String) async throws -> String = { _ in throw OrbitError(tr("no AI set up yet", "noch keine KI eingerichtet")) }
    /// Says a line in an Orbit's voice (with a look), and returns once it's been said.
    @ObservationIgnored var say: (_ line: String, _ voice: String, _ look: String) async -> Void = { _, _, _ in }
    @ObservationIgnored private var socket: UDPSocket?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var chatting = false
    @ObservationIgnored private var lastChat = -100.0
    @ObservationIgnored private var turns: [String] = []

    init(settings: Settings) { self.settings = settings }

    var me: String {
        if settings.peerId.isEmpty { settings.peerId = UUID().uuidString.lowercased() }
        return settings.peerId
    }

    func start() {
        guard settings.peersOn else { stop(); return }
        guard loop == nil else { return }
        socket = UDPSocket(port: Self.discoveryPort) { [weak self] data, from in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.heard(data, from) } }
        }
        listener = try? NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: Self.port)!)
        listener?.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.read(connection, Data()) } }
        }
        listener?.start(queue: .main)
        loop = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                beacon(everyone: round % 8 == 0)   // the whole network every 32 s, friends every 4
                round += 1
                let now = uptime()
                nearby.removeAll { now - $0.lastSeen > ($0.id.hasPrefix("at:") ? 120 : Self.stale) }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    func stop() {
        loop?.cancel(); loop = nil
        socket?.stop(); socket = nil
        listener?.cancel(); listener = nil
        nearby = []
    }

    private func beacon(everyone: Bool) {
        guard let socket else { return }
        let data = Data(Self.encode(Beacon(id: me, name: settings.name, voice: settings.voice, port: Int(Self.port), seesPerson: seesPerson(), busy: isBusy())).utf8)
        let targets = everyone ? LocalNet.wifiAddress().map(LocalNet.neighbours) ?? [] : nearby.map(\.address)
        for host in targets { socket.send(data, to: host, Self.discoveryPort) }
    }

    static func encode(_ b: Beacon) -> String {
        JSON.text(["v": 1, "id": b.id, "name": b.name, "voice": b.voice, "port": b.port, "seesPerson": b.seesPerson, "busy": b.busy] as [String: Any])
    }

    static func parse(_ text: String, me: String) -> Beacon? {
        guard let json = JSON.object(text), let port = json.number("port").map({ Int($0) }), (1...65_535).contains(port) else { return nil }
        let id = json.string("id")
        guard !id.isEmpty, id != me else { return nil }
        return Beacon(id: id, name: json.string("name").isEmpty ? "Orbit" : json.string("name"), voice: json.string("voice").isEmpty ? "Puck" : json.string("voice"),
                      port: port, seesPerson: json.bool("seesPerson") ?? false, busy: json.bool("busy") ?? false)
    }

    private func heard(_ data: Data, _ from: String) {
        guard let b = Self.parse(String(decoding: data, as: UTF8.self), me: me) else { return }
        remember(Peer(id: b.id, name: b.name, voice: b.voice, address: from, port: b.port, seesPerson: b.seesPerson, busy: b.busy, lastSeen: uptime()))
    }

    private func remember(_ peer: Peer) {
        nearby.removeAll { $0.id == peer.id || $0.address == peer.address }
        nearby.append(peer)
        nearby.sort { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// Android phones announce themselves only by broadcast, which iOS doesn't pass on. So: knock on each
    /// address's Orbit port and see who answers like an Orbit.
    func search() async {
        guard let own = LocalNet.wifiAddress() else { status = tr("This iPhone isn't on Wi-Fi", "Dieses iPhone ist nicht im WLAN"); return }
        status = tr("Looking around the network…", "Sieht sich im Netz um …")
        let knock = Data((JSON.text(["type": "hello", "fromId": ""]) + "\n").utf8)
        let hosts = LocalNet.neighbours(of: own).filter { host in !nearby.contains { $0.address == host } }
        var answered: [String] = []
        await withTaskGroup(of: String?.self) { group in
            var waiting = hosts.makeIterator()
            func next() {
                guard let host = waiting.next() else { return }
                group.addTask {
                    let answer = try? await LocalNet.exchange(host, Peers.port, send: knock, limit: 4096, connectWithin: 1, answerWithin: 2) { $0.contains(10) }
                    guard let answer, let reason = JSON.object(answer)?.string("reason"), ["invalid_peer", "busy"].contains(reason) else { return nil }
                    return host
                }
            }
            for _ in 0..<40 { next() }
            for await host in group { if let host { answered.append(host) }; next() }
        }
        for host in answered { remember(Peer(id: "at:\(host)", name: "Orbit", voice: "Puck", address: host, port: Int(Self.port), seesPerson: false, busy: false, lastSeen: uptime())) }
        status = nearby.isEmpty ? tr("No other Orbit found", "Kein anderer Orbit gefunden") : ""
    }

    // MARK: Chatting

    /// Whoever sees you plays both sides, like a phone call; if nobody does, each plays its own lines.
    static func playsHere(iSee: Bool, theySee: Bool, mine: Bool) -> Bool { iSee ? true : theySee ? false : mine }

    /// Peers sharing a name get their voice and the end of their address: "Orbit (Puck, .42)".
    static func labels(_ peers: [Peer], own: String) -> [String: String] {
        func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).lowercased() }
        var counts = [key(own): 1]
        for p in peers { counts[key(p.name), default: 0] += 1 }
        return Dictionary(uniqueKeysWithValues: peers.map { p in
            (p.id, counts[key(p.name)]! > 1 ? "\(p.name) (\(p.voice), .\(p.address.split(separator: ".").last ?? ""))" : p.name)
        })
    }

    func chat(with id: String? = nil, topic: String = "") -> String {
        guard settings.peersOn else { return "Nearby Orbit chat is switched off in settings." }
        guard !chatting, uptime() - lastChat > Self.minGap else { return "Just finished chatting; wait a moment before starting another." }
        chatting = true
        lastChat = uptime()
        let known = !nearby.isEmpty
        Task {
            defer { chatting = false }
            if !known { await search() }
            guard let peer = id.flatMap({ id in nearby.first { $0.id == id } }) ?? nearby.first(where: { !$0.busy }) ?? nearby.first else {
                await say(settings.german ? "Ich finde gerade keinen anderen Orbit hier." : "I can't find another Orbit here right now.", settings.voice, "sad")
                return
            }
            do { try await banter(peer, topic) } catch { status = tr("The chat with \(peer.name) didn't work: \(error.localizedDescription)", "Der Plausch mit \(peer.name) hat nicht geklappt: \(error.localizedDescription)") }
        }
        return known ? "Started a quick chat with \(nearby.first?.name ?? "the other Orbit"). Say one short word about it and then be quiet." : "Looking for another Orbit first; you'll say hello if there is one. Mention that briefly."
    }

    private static let oneLine = "(1 to 2 sentences, plain spoken words, no emojis or stage directions)"

    private func line(_ prompt: String) async throws -> String {
        let text = try await ask(prompt + Prompts.language(settings.language)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw OrbitError(tr("nothing came to mind", "mir ist nichts eingefallen")) }
        return String(text.prefix(400))
    }

    private func banter(_ first: Peer, _ topic: String) async throws {
        for _ in 0..<25 where isBusy() { try await Task.sleep(for: .milliseconds(200)) }   // let the conversation finish
        var peer = first
        var history: [String] = []
        let talk = String(UUID().uuidString.prefix(8)).lowercased()
        status = tr("Chatting with \(peer.name)…", "Plaudert mit \(peer.name) …")
        var mine = try await line("You are \(settings.name). \(settings.personality)\n\nYou are starting a short, friendly, natural banter with another Orbit named \(peer.name) on the same Wi-Fi. "
            + (topic.isEmpty ? "" : "Topic: \(topic). ") + "Say ONE short, casual opening line \(Self.oneLine).")
        for turn in [1, 3] {
            history.append("\(settings.name): \(mine)")
            if let fresh = nearby.first(where: { $0.id == peer.id }) { peer = fresh }
            if Self.playsHere(iSee: seesPerson(), theySee: peer.seesPerson, mine: true) { await say(mine, settings.voice, "happy") }
            let answer = try await send(peer, talk, turn, history, mine)
            guard answer.bool("ok") == true, !answer.string("reply").isEmpty else { break }
            if !answer.string("name").isEmpty { peer.name = answer.string("name") }
            if !answer.string("voice").isEmpty { peer.voice = answer.string("voice") }
            peer.seesPerson = answer.bool("seesPerson") ?? peer.seesPerson
            let theirs = String(answer.string("reply").prefix(400))
            history.append("\(peer.name): \(theirs)")
            if Self.playsHere(iSee: seesPerson(), theySee: peer.seesPerson, mine: false) { await say(theirs, peer.voice, turn == 1 ? "curious" : "content") }
            if turn == 1 {
                mine = try await line("You are \(settings.name). \(settings.personality)\n\nYou are mid-banter with another Orbit named \(peer.name).\nConversation so far:\n"
                    + history.map { "- \($0)\n" }.joined() + "\nReply with ONE short, playful follow-up \(Self.oneLine).")
            }
        }
        status = tr("Chatted with \(peer.name)", "Hat mit \(peer.name) geplaudert")
    }

    private func send(_ peer: Peer, _ talk: String, _ turn: Int, _ history: [String], _ last: String) async throws -> [String: Any] {
        let body: [String: Any] = ["type": "line", "fromId": me, "fromName": settings.name, "fromVoice": settings.voice, "seesPerson": seesPerson(),
                                   "convoId": talk, "turn": turn, "maxTurns": Self.maxTurns, "history": history, "text": last]
        guard let port = UInt16(exactly: peer.port) else { return [:] }
        let data = try await LocalNet.exchange(peer.address, port, send: JSON.data(body) + Data([10]), limit: 65_536, connectWithin: 4, answerWithin: 25) { $0.contains(10) }
        return JSON.object(data) ?? [:]
    }

    private func read(_ connection: NWConnection, _ sofar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, ended, error in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                let all = sofar + (data ?? Data())
                guard all.contains(10) || ended else {
                    if error != nil || all.count > 65_536 { connection.cancel() } else { self.read(connection, all) }
                    return
                }
                var from = ""
                if case .hostPort(let host, _) = connection.endpoint { from = "\(host)".split(separator: "%").first.map(String.init) ?? "" }
                Task {
                    let answer = await self.answer(JSON.object(all) ?? [:], from: from)
                    connection.send(content: JSON.data(answer) + Data([10]), completion: .contentProcessed { _ in connection.cancel() })
                }
            } }
        }
    }

    func answer(_ request: [String: Any], from: String) async -> [String: Any] {
        guard settings.peersOn, !isBusy() else { return ["ok": false, "reason": "busy"] }
        let id = request.string("fromId")
        guard !id.isEmpty, id != me else { return ["ok": false, "reason": "invalid_peer"] }
        let turn = Int(request.number("turn") ?? -1), most = Int(request.number("maxTurns") ?? 4).clamped(to: 1...Self.maxTurns)
        let mark = "\(request.string("convoId")):\(turn)"
        guard !request.string("convoId").isEmpty, (0..<most).contains(turn), !turns.contains(mark) else { return ["ok": false, "reason": "turn_rejected"] }
        turns = turns.suffix(63) + [mark]
        let name = request.string("fromName").isEmpty ? "Orbit" : String(request.string("fromName").prefix(40)), sees = request.bool("seesPerson") ?? false
        if !from.isEmpty { remember(Peer(id: id, name: name, voice: request.string("fromVoice"), address: from, port: Int(Self.port), seesPerson: sees, busy: false, lastSeen: uptime())) }
        let history = ((request["history"] as? [String]) ?? []).suffix(6).map { "- \($0.prefix(400))\n" }.joined()
        do {
            let reply = try await line("You are \(settings.name). \(settings.personality)\n\nAnother Orbit on your Wi-Fi named \(name) is chatting with you.\n"
                + (history.isEmpty ? "" : "Conversation so far:\n\(history)") + "\nReply in character with ONE short, natural line \(Self.oneLine).")
            let iSee = seesPerson()
            if Self.playsHere(iSee: iSee, theySee: sees, mine: true) { await say(reply, settings.voice, "happy") }
            return ["ok": true, "name": settings.name, "voice": settings.voice, "seesPerson": iSee, "reply": reply]
        } catch {
            return ["ok": false, "reason": "empty_reply"]
        }
    }
}
