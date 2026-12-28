import CryptoKit
import Foundation
import Observation

/// Talks to Orbit Desk (desk/orbit_desk.py) on your computer, unchanged from the Android app's protocol 3:
/// pairing with a 6-digit code, then signed requests and encrypted answers, on your own network only.
@Observable final class DeskLink {
    static let port: UInt16 = 47800, discoveryPort: UInt16 = 47801

    /// How the connection for agent news is doing, for settings.
    private(set) var news = ""
    private(set) var connected = false
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored var status: () -> [String: String] = { [:] }
    @ObservationIgnored var onNews: ([AgentEvent]) -> Void = { _ in }

    init(settings: Settings) { self.settings = settings }

    var paired: Bool { settings.deskOn && !settings.deskAddress.isEmpty && !settings.deskSecret.isEmpty }
    var canShowScreen: Bool { paired && settings.deskScreen }

    struct Found: Identifiable, Equatable, Sendable { var name: String; var address: String; var id: String { address } }

    /// Asks every address on the Wi-Fi whether Orbit Desk is there.
    func find() async throws -> [Found] {
        guard let me = LocalNet.wifiAddress() else { throw OrbitError(tr("This iPhone isn't on Wi-Fi", "Dieses iPhone ist nicht im WLAN")) }
        let found = Shared<[Found]>([])
        guard let socket = UDPSocket(heard: { data, from in
            let parts = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count >= 2, parts[0] == "ORBIT-DESK", UInt16(parts[1]) != nil else { return }
            let address = "\(from):\(parts[1])"
            let one = Found(name: parts.count > 2 ? parts[2] : address, address: address)
            found.change { if !$0.contains(one) { $0.append(one) } }
        }) else { throw OrbitError(tr("Couldn't search the network", "Das Netz konnte nicht durchsucht werden")) }
        defer { socket.stop() }
        for _ in 0..<2 {   // twice: Wi-Fi loses a packet now and then
            for (i, host) in LocalNet.neighbours(of: me).enumerated() {
                socket.send(Data("ORBIT-DESK?".utf8), to: host, Self.discoveryPort)
                if i % 32 == 31 { try await Task.sleep(for: .milliseconds(20)) }
            }
            try await Task.sleep(for: .seconds(1))
        }
        return found.value
    }

    // MARK: Requests

    private struct Answer { var status: Int; var headers: [String: String]; var body: Data }

    static func parse(_ all: Data) -> (status: Int, headers: [String: String], body: Data)? {
        guard let split = all.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: all[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count > 1, let status = Int(first[1]) else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 { headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        return (status, headers, Data(all[split.upperBound...]))
    }

    private func request(_ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:], within: Double = 10) async throws -> Answer {
        guard let (host, port) = LocalNet.split(settings.deskAddress, port: Self.port) else { throw OrbitError(tr("no computer address yet: tap Find my computer", "noch keine Adresse: tippe auf „Computer suchen“")) }
        var head = "\(method) \(path) HTTP/1.0\r\nHost: \(host)\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        if let body { head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        let all: Data
        do {
            all = try await LocalNet.exchange(host, port, send: Data((head + "\r\n").utf8) + (body ?? Data()), answerWithin: within)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw OrbitError(tr("couldn't reach the computer (is Orbit Desk running?)", "der Computer ist nicht erreichbar (läuft Orbit Desk?)"))
        }
        guard let answer = Self.parse(all) else { throw OrbitError(tr("odd answer from the computer", "unverständliche Antwort vom Computer")) }
        return Answer(status: answer.status, headers: answer.headers, body: answer.body)
    }

    private func problem(_ answer: Answer) -> String {
        let error = JSON.object(answer.body)?.string("error") ?? ""
        switch answer.status {
        case 401: return error == "wrong pairing code" ? tr("Orbit Desk on the computer is an older version: update it", "Orbit Desk auf dem Computer ist veraltet: bitte aktualisieren") : error.isEmpty || error == "not paired: pair again" ? tr("not paired: tap Pair again", "nicht gekoppelt: bitte neu koppeln") : error
        case 404: return tr("Orbit Desk on the computer is an older version: update it", "Orbit Desk auf dem Computer ist veraltet: bitte aktualisieren")
        case 423: return tr("sharing is paused on the computer", "die Freigabe ist auf dem Computer pausiert")
        case 429: return tr("too many wrong codes; wait a minute", "zu viele falsche Codes; warte eine Minute")
        default: return error.isEmpty ? tr("the computer answered \(answer.status)", "der Computer antwortete mit \(answer.status)") : error
        }
    }

    static func signature(secret: Data, method: String, path: String, time: String, nonce: String, body: Data = Data()) -> String {
        let text = [method, path, time, nonce, DeskCrypto.hex(DeskCrypto.sha256(body))].joined(separator: "\n")
        return DeskCrypto.hex(DeskCrypto.hmac(DeskCrypto.hkdf(secret, salt: nil, info: Data("auth".utf8)), Data(text.utf8)))
    }

    /// A request only this paired iPhone can make; the answer is decrypted, and refused if it was changed on the way.
    private func signedGet(_ path: String, within: Double = 10) async throws -> Data {
        guard let secret = Data(base64Encoded: settings.deskSecret), !secret.isEmpty else { throw OrbitError(tr("not paired yet: type the code Orbit Desk shows and tap Pair", "noch nicht gekoppelt: gib den Code aus Orbit Desk ein und tippe auf „Koppeln“")) }
        let time = String(Int(Date.now.timeIntervalSince1970)), nonce = DeskCrypto.hex(DeskCrypto.random(16))
        let sig = Self.signature(secret: secret, method: "GET", path: path, time: time, nonce: nonce)
        let answer = try await request("GET", path, headers: ["X-Orbit-Device": settings.deskDeviceId, "X-Orbit-Time": time, "X-Orbit-Nonce": nonce, "X-Orbit-Sig": sig], within: within)
        guard answer.status == 200 else { throw OrbitError(problem(answer)) }
        guard answer.headers["x-orbit-enc"] == "1",
              let plain = try? DeskCrypto.open(DeskCrypto.hkdf(secret, salt: nil, info: Data("enc".utf8)), answer.body, aad: Data(sig.utf8)) else {
            throw OrbitError(tr("the computer's answer didn't check out (changed on the way?), so it was ignored", "die Antwort des Computers war nicht echt (unterwegs verändert?) und wurde verworfen"))
        }
        return plain
    }

    // MARK: Pairing

    /// Pairs using the code the computer shows. Returns the computer's name.
    func pair(code: String) async throws -> String {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.count == 6, code.allSatisfy(\.isNumber) else { throw OrbitError(tr("type the 6-digit code Orbit Desk shows", "gib den sechsstelligen Code aus Orbit Desk ein")) }
        if settings.deskDeviceId.isEmpty { settings.deskDeviceId = DeskCrypto.hex(DeskCrypto.random(16)) }
        let device = settings.deskDeviceId
        // 1) Swap public keys (a new pair each time; only the shared secret is kept)
        let mine = P256.KeyAgreement.PrivateKey(), pub = mine.publicKey.x963Representation, nonce = DeskCrypto.random(16)
        let first = try await request("POST", "/pair", body: JSON.data(["device_id": device, "phone_pub": pub.base64EncodedString(), "phone_nonce": nonce.base64EncodedString()]))
        guard first.status == 200 else { throw OrbitError(problem(first)) }
        guard let json = JSON.object(first.body), let theirs = Data(base64Encoded: json.string("desk_pub")), let theirNonce = Data(base64Encoded: json.string("desk_nonce")),
              let shared = try? DeskCrypto.sharedSecret(mine, theirs) else { throw OrbitError(tr("odd answer from the computer", "unverständliche Antwort vom Computer")) }
        let swapped = DeskCrypto.transcript(Data(device.utf8), pub, nonce, theirs, theirNonce)
        let secret = DeskCrypto.hkdf(shared, salt: DeskCrypto.sha256(swapped), info: Data("orbit-desk v3".utf8))
        // 2) Prove we know the code, tied to this swap
        let key = Data(code.utf8)
        let second = try await request("POST", "/pair/confirm", body: JSON.data(["device_id": device, "phone_proof": DeskCrypto.hmac(key, Data("phone".utf8) + swapped).base64EncodedString()]))
        guard second.status == 200 else { throw OrbitError(second.status == 401 ? tr("the pairing code is wrong", "der Kopplungscode ist falsch") : problem(second)) }
        // 3) And check the computer knows it too: otherwise something else answered, pretending to be it
        guard let confirmed = JSON.object(second.body), let proof = Data(base64Encoded: confirmed.string("desk_proof")),
              DeskCrypto.same(proof, DeskCrypto.hmac(key, Data("desk".utf8) + swapped)) else {
            throw OrbitError(tr("the computer couldn't prove it knows the code, so it may not be your computer. Not paired; try again on your home network", "der Computer konnte nicht beweisen, dass er den Code kennt; vielleicht ist es nicht deiner. Nicht gekoppelt, versuch es in deinem Heimnetz noch einmal"))
        }
        settings.deskSecret = secret.base64EncodedString()
        if !confirmed.string("name").isEmpty { settings.deskName = confirmed.string("name") }
        settings.deskOn = true
        restart()
        return settings.deskName.isEmpty ? "the computer" : settings.deskName
    }

    func unpair() {
        settings.deskSecret = ""
        settings.deskName = ""
        settings.agentBoot = ""
        settings.agentSince = 0
        stop()
    }

    /// "Studio-Mac" or "Studio-Mac (sharing is paused there)".
    func test() async throws -> String {
        let info = JSON.object(try await signedGet("/check")) ?? [:]
        if !info.string("name").isEmpty { settings.deskName = info.string("name") }
        return settings.deskName + (info.bool("paused") == true ? " (sharing is paused there)" : "")
    }

    func screenshot() async throws -> Data { try await signedGet("/screen", within: 15) }

    // MARK: News from agents

    static func eventsPath(since: Int, boot: String, status: [String: String], quick: Bool) -> String {
        var query = [("since", String(since)), ("boot", boot)] + status.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        if quick { query.append(("wait", "0")) }
        let safe = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128))).union(CharacterSet(charactersIn: "-._~"))
        return "/events?" + query.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }.joined(separator: "&")
    }

    /// Keeps one request open ("anything new?"), which Orbit Desk answers the moment news arrives.
    func start() {
        guard listening == nil else { return }
        listening = Task { [weak self] in
            var wait = 2.0
            while !Task.isCancelled {
                guard let self else { return }
                guard paired, settings.agentsOn else {
                    connected = false
                    news = ""
                    try? await Task.sleep(for: .seconds(3))
                    continue
                }
                do {
                    let path = Self.eventsPath(since: settings.agentSince, boot: settings.agentBoot, status: status(), quick: !connected)
                    let json = JSON.object(try await signedGet(path, within: 30)) ?? [:]
                    let boot = json.string("boot")
                    let events = json.list("events").map { e in
                        AgentEvent(id: "desk:\(boot):\(e.string("id"))", kind: e.string("kind"), message: e.string("message"), source: e.string("source"), move: e.string("move"))
                    }
                    if boot != settings.agentBoot { settings.agentBoot = boot }
                    let next = Int(json.number("next") ?? Double(settings.agentSince))
                    if !events.isEmpty { onNews(events) }          // saved first, then marked as fetched
                    if next != settings.agentSince { settings.agentSince = next }
                    connected = true
                    news = tr("Connected to ", "Verbunden mit ") + (settings.deskName.isEmpty ? tr("the computer", "dem Computer") : settings.deskName)
                    wait = 2
                } catch {
                    guard !Task.isCancelled else { return }
                    connected = false
                    news = tr("Not connected: ", "Nicht verbunden: ") + error.localizedDescription
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(wait * 2, 30)
                }
            }
        }
    }

    func stop() { listening?.cancel(); listening = nil; connected = false; news = "" }
    func restart() { stop(); start() }
}
