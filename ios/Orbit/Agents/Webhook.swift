import Foundation
import Network
import Observation

/// A tiny web server on the iPhone for scripts, build tools and Hermes: `POST /notify` with your secret
/// token. Off until you switch it on. It can only pass on short news; there's nothing to read or control.
@Observable final class Webhook {
    static let port: UInt16 = 47804
    private(set) var status = ""
    private(set) var running = false
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var recent: [Double] = []
    @ObservationIgnored var onNews: (AgentEvent) -> Bool = { _ in false }

    init(settings: Settings) { self.settings = settings }

    var address: String? { LocalNet.wifiAddress().map { "http://\($0):\(Self.port)/notify" } }

    static func newToken() -> String {
        DeskCrypto.random(24).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    func start() {
        guard settings.webhookOn else { stop(); return }
        guard listener == nil else { return }
        if settings.webhookToken.isEmpty { settings.webhookToken = Self.newToken() }
        do {
            let new = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: Self.port)!)
            new.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.changed(state) } }
            }
            new.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.read(connection, Data()) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { connection.cancel() }   // nobody holds the door open
            }
            listener = new
            new.start(queue: .main)
        } catch {
            status = tr("Couldn't start: \(error.localizedDescription)", "Start fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    func stop() { listener?.cancel(); listener = nil; running = false; status = "" }

    private func changed(_ state: NWListener.State) {
        switch state {
        case .ready: running = true; status = ""
        case .failed(let error): stop(); status = tr("Stopped: \(error.localizedDescription)", "Angehalten: \(error.localizedDescription)")
        case .waiting(let error): status = tr("Waiting for the network: \(error.localizedDescription)", "Wartet auf das Netz: \(error.localizedDescription)")
        default: break
        }
    }

    private func read(_ connection: NWConnection, _ sofar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, ended, error in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                let all = sofar + (data ?? Data())
                if let request = Request(all) { self.reply(connection, self.answer(request)) }
                else if all.count > 16_384 { self.reply(connection, (413, "too big")) }
                else if ended || error != nil { connection.cancel() }
                else { self.read(connection, all) }
            } }
        }
    }

    private func reply(_ connection: NWConnection, _ answer: (Int, String)) {
        let body = JSON.data(answer.0 == 200 ? ["ok": true, "result": answer.1] : ["ok": false, "error": answer.1])
        let head = "HTTP/1.1 \(answer.0) \(answer.0 == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// A whole request, or nil while more is still coming.
    struct Request {
        var method: String, path: String, headers: [String: String], body: Data
        init?(_ data: Data) {
            guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
            let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let first = lines[0].split(separator: " ").map(String.init)
            method = first.first ?? ""
            path = first.count > 1 ? first[1] : ""
            headers = [:]
            for line in lines.dropFirst() {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2 { headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces) }
            }
            let length = Int(headers["content-length"] ?? "") ?? 0
            guard length >= 0, data.distance(from: split.upperBound, to: data.endIndex) >= length else { return nil }
            body = Data(data[split.upperBound...].prefix(length))
        }
    }

    func answer(_ request: Request, now: Double = uptime()) -> (Int, String) {
        // A web page in a browser on the network can't use it: pages always send Origin
        guard request.headers["origin"] == nil else { return (403, "not from a web page") }
        recent = recent.filter { now - $0 < 60 }
        guard recent.count < 30 else { return (429, "too many requests; wait a minute") }
        recent.append(now)
        let given = request.headers["authorization"].map { $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : $0 } ?? ""
        guard !settings.webhookToken.isEmpty, DeskCrypto.same(DeskCrypto.sha256(Data(given.utf8)), DeskCrypto.sha256(Data(settings.webhookToken.utf8))) else {
            return (401, "wrong or missing token")
        }
        guard request.method == "POST", request.path.split(separator: "?").first == "/notify" else { return (404, "use POST /notify") }
        guard let json = JSON.object(request.body) else { return (400, "send a JSON object") }
        let kind = json.string("kind").isEmpty ? "info" : json.string("kind")
        guard AgentKind(kind) != nil else { return (400, "kind must be one of: " + AgentKind.allCases.map(\.rawValue).joined(separator: ", ")) }
        guard !json.string("message").isEmpty || !json.string("source").isEmpty else { return (400, "say something in message") }
        let id = json.string("id")
        let event = AgentEvent(id: id.isEmpty ? "hook:\(UUID().uuidString)" : "hook:\(json.string("source")):\(id)", kind: kind, message: json.string("message"), source: json.string("source"))
        return (200, onNews(event) ? "received" : "already known")
    }
}
