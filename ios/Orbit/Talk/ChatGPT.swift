import AuthenticationServices
import CryptoKit
import Foundation
import Network
import Observation
import Security
import UIKit

/// "Sign in with ChatGPT": lets an open-source app use the person's own ChatGPT plan. OpenAI's published
/// flow for such apps, step by step: https://developers.openai.com/siwc/token-sharing-open-source/sign-in
/// The password is typed on OpenAI's own page; Orbit only ever holds the tokens, in the Keychain.
@Observable final class ChatGPTLogin {
    /// What's kept about the account. The issued client ID outlives signing out, as OpenAI asks.
    struct Account: Codable, Equatable {
        var clientId: String, subject: String, email: String
        var idToken = "", access = "", refresh = "", scopes: [String] = [], until = Date.distantPast
        var usable: Bool { !refresh.isEmpty && scopes.contains("chatgpt.tokens.use.direct") }
    }

    private(set) var account: Account?
    private(set) var busy = false
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let base: URL
    @ObservationIgnored private var renewing: Task<Account, any Error>?
    @ObservationIgnored private let window = Window()

    static let resource = "https://api.openai.com/v1"
    static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static let issuer = "https://auth.openai.com"

    init(settings: Settings, base: URL = URL(string: "https://auth.openai.com/")!) {
        self.settings = settings
        self.base = base
        account = try? JSONDecoder().decode(Account.self, from: Data(settings.chatGPTAccount.utf8))
    }

    private func keep(_ new: Account?) {
        account = new
        settings.chatGPTAccount = new.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    // MARK: Signing in

    /// One attempt's secrets.
    struct Attempt {
        var clientId: String?      // from an earlier sign-in
        var state = random(), nonce = random(), verifier = random()
        var redirect = ""
        static func random() -> String { ChatGPTLogin.base64url(DeskCrypto.random(32)) }
    }

    func page(_ attempt: Attempt) -> URL {
        if settings.agentHostId.isEmpty { settings.agentHostId = "urn:uuid:" + UUID().uuidString.lowercased() }
        var items = [
            "client_id": attempt.clientId ?? "dynamic_agent_client", "ext_agent_host_id": settings.agentHostId, "response_type": "code",
            "redirect_uri": attempt.redirect, "scope": Self.scope, "resource": Self.resource, "state": attempt.state, "nonce": attempt.nonce,
            "code_challenge_method": "S256", "code_challenge": Self.base64url(Data(SHA256.hash(data: Data(attempt.verifier.utf8))))
        ]
        if attempt.clientId == nil { items["agent_name_hint"] = "Orbit" }
        else if let account {
            if !account.idToken.isEmpty { items["id_token_hint"] = account.idToken }
            if !account.email.isEmpty { items["login_hint"] = account.email }
        }
        var parts = URLComponents(url: base.appending(path: "api/accounts/authorize"), resolvingAgainstBaseURL: false)!
        parts.percentEncodedQuery = Self.form(items)
        return parts.url!
    }

    /// Opens OpenAI's page in the system's own sign-in window and waits for it to come back.
    func signIn(another: Bool = false) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var attempt = Attempt(clientId: another ? nil : account?.clientId)
        let door = try Doorway()
        defer { door.close() }
        attempt.redirect = "http://127.0.0.1:\(try await door.open())/auth/callback"
        // A code from an authenticator app means leaving Orbit for a moment
        let time = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(time) }

        let answer: [String: String] = try await withCheckedThrowingContinuation { reply in
            var waiting: CheckedContinuation<[String: String], any Error>? = reply
            // The answer arrives at the doorway; the scheme is only there because iOS asks for one
            let session = ASWebAuthenticationSession(url: page(attempt), callback: .customScheme("orbit-companion")) { _, error in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    waiting?.resume(throwing: error ?? CancellationError())
                    waiting = nil
                } }
            }
            session.presentationContextProvider = window
            door.onAnswer = { answer in
                waiting?.resume(returning: answer)
                waiting = nil
                session.cancel()
            }
            if !session.start() { waiting?.resume(throwing: OrbitError(tr("The sign-in window didn't open", "Das Anmeldefenster ging nicht auf"))); waiting = nil }
        }
        try await finish(attempt, answer)
    }

    /// Turns what came back into an account, checking every step.
    func finish(_ attempt: Attempt, _ answer: [String: String]) async throws {
        guard answer["state"] == attempt.state else { throw OrbitError(tr("The sign-in didn't match. Please try again", "Die Anmeldung passte nicht zusammen. Bitte noch einmal versuchen")) }
        if let error = answer["error"] {
            throw OrbitError(error == "access_denied" ? tr("You didn't allow it", "Du hast es nicht erlaubt") : tr("ChatGPT refused: \(error)", "ChatGPT lehnt ab: \(error)"))
        }
        guard let code = answer["code"], !code.isEmpty else { throw OrbitError(tr("The sign-in wasn't completed", "Die Anmeldung wurde nicht abgeschlossen")) }
        if let old = attempt.clientId, let new = answer["client_id"], new != old { throw OrbitError(tr("That was a different account", "Das war ein anderes Konto")) }
        guard let client = attempt.clientId ?? answer["client_id"], !client.isEmpty, client != "dynamic_agent_client" else { throw OrbitError(tr("ChatGPT didn't register Orbit", "ChatGPT hat Orbit nicht registriert")) }

        let tokens = try await token(["grant_type": "authorization_code", "client_id": client, "code": code, "code_verifier": attempt.verifier, "redirect_uri": attempt.redirect, "resource": Self.resource])
        let keys = try await Wire.get(base.appending(path: ".well-known/jwks.json"), [:]) { Refused.words("ChatGPT", $0, $1) }.list("keys")
        let who = try Self.check(tokens.string("id_token"), keys: keys, audience: client, nonce: attempt.nonce)
        if attempt.clientId != nil, let account, account.subject != who.string("sub") { throw OrbitError(tr("That was a different account", "Das war ein anderes Konto")) }
        var new = Account(clientId: client, subject: who.string("sub"), email: who.string("email"), idToken: tokens.string("id_token"))
        Self.fill(&new, tokens)
        settings.chatGPTModel = ""   // another account may offer others
        keep(new)
        guard new.usable else { throw OrbitError(tr("You're signed in, but Orbit may not use your ChatGPT plan. Sign in again and allow it", "Du bist angemeldet, aber Orbit darf deinen ChatGPT-Plan nicht nutzen. Melde dich noch einmal an und erlaube es")) }
    }

    private static func fill(_ account: inout Account, _ tokens: [String: Any]) {
        account.access = tokens.string("access_token")
        if !tokens.string("refresh_token").isEmpty { account.refresh = tokens.string("refresh_token") }
        if !tokens.string("scope").isEmpty { account.scopes = tokens.string("scope").split(separator: " ").map(String.init) }
        account.until = Date.now.addingTimeInterval(tokens.number("expires_in") ?? 3600)
    }

    private func token(_ fields: [String: String], path: String = "api/accounts/oauth/token") async throws -> [String: Any] {
        var request = URLRequest(url: base.appending(path: path), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.form(fields).utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0, body = String(decoding: data.prefix(4000), as: UTF8.self)
        guard code == 200 else { throw Refused(code: code, body: body, words: tr("ChatGPT didn't accept the sign-in (\(code))", "ChatGPT hat die Anmeldung nicht angenommen (\(code))")) }
        return JSON.object(data) ?? [:]
    }

    // MARK: Staying signed in

    /// A token that's good for a while. Renewed one at a time, since each renewal replaces the last.
    func access(fresh: Bool = false) async throws -> String {
        guard let account, account.usable else { throw OrbitError(tr("Sign in with ChatGPT in Settings", "Melde dich in den Einstellungen mit ChatGPT an")) }
        if !fresh, account.until.timeIntervalSinceNow > 300 { return account.access }
        if let renewing { return try await renewing.value.access }
        let task = Task { () throws -> Account in
            var new = account
            do {
                Self.fill(&new, try await token(["grant_type": "refresh_token", "client_id": account.clientId, "refresh_token": account.refresh, "resource": Self.resource]))
            } catch let error as Refused {
                let json = JSON.object(error.body)
                let why = json?.object("error")?.string("code") ?? json?.string("error") ?? ""
                if ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"].contains(why) {
                    new.access = ""; new.refresh = ""
                    keep(new)
                    throw OrbitError(tr("Your ChatGPT sign-in has run out. Sign in again in Settings", "Deine ChatGPT-Anmeldung ist abgelaufen. Melde dich in den Einstellungen neu an"))
                }
                throw error
            }
            keep(new)
            return new
        }
        renewing = task
        defer { renewing = nil }
        return try await task.value.access
    }

    /// Ends the session at OpenAI too. False if that couldn't be confirmed.
    func signOut() async -> Bool {
        guard var old = account else { return true }
        renewing?.cancel()
        let confirmed: Bool = if old.refresh.isEmpty { true } else {
            (try? await token(["token": old.refresh, "token_type_hint": "refresh_token", "client_id": old.clientId], path: "api/accounts/oauth/revoke")) != nil
        }
        old.idToken = ""; old.access = ""; old.refresh = ""; old.scopes = []
        keep(old)
        settings.chatGPTModel = ""
        return confirmed
    }

    // MARK: Small print

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func bytes(_ text: String) -> Data? {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
    static func form(_ fields: [String: String]) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }.joined(separator: "&")
    }

    /// Checks that OpenAI signed this ID token, for us, just now. Returns what it says about the person.
    static func check(_ token: String, keys: [[String: Any]], audience: String, nonce: String, now: Date = .now) throws -> [String: Any] {
        let bad = OrbitError(tr("ChatGPT's sign-in couldn't be verified", "Die Anmeldung bei ChatGPT ließ sich nicht prüfen"))
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let head = bytes(parts[0]).flatMap(JSON.object), let body = bytes(parts[1]).flatMap(JSON.object), let signature = bytes(parts[2]),
              head.string("alg") == "RS256", let key = keys.first(where: { $0.string("kid") == head.string("kid") && $0.string("kty") == "RSA" }),
              let n = bytes(key.string("n")), let e = bytes(key.string("e")) else { throw bad }
        // iOS wants the two numbers of an RSA key wrapped the ASN.1 way
        func wrap(_ tag: UInt8, _ content: Data) -> Data {
            var size = [UInt8](), left = content.count
            if left < 128 { size = [UInt8(left)] } else { while left > 0 { size.insert(UInt8(left & 255), at: 0); left >>= 8 }; size.insert(0x80 | UInt8(size.count), at: 0) }
            return Data([tag] + size) + content
        }
        func number(_ data: Data) -> Data { wrap(2, (data.first ?? 0) >= 128 ? Data([0]) + data : data) }
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let publicKey = SecKeyCreateWithData(wrap(0x30, number(n) + number(e)) as CFData, attributes as CFDictionary, nil),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256, Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil) else { throw bad }
        let audiences = body["aud"] as? [String] ?? [body.string("aud")]
        guard body.string("iss") == issuer, audiences.contains(audience), body.string("nonce") == nonce, !body.string("sub").isEmpty,
              let until = body.number("exp"), until > now.timeIntervalSince1970 - 60 else { throw bad }
        return body
    }

    private final class Window: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor(windowScene: scenes[0])
        }
    }
}

/// A web address on this iPhone, reachable only from this iPhone, for the one visit that ends the sign-in.
final class Doorway {
    var onAnswer: ([String: String]) -> Void = { _ in }
    private let listener: NWListener

    init() throws {
        let only = NWParameters.tcp
        only.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: only)
    }

    /// Returns the port it was given.
    func open() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.read(connection, Data()) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { connection.cancel() }
        }
        return try await withCheckedThrowingContinuation { reply in
            let listener = listener, told = Shared(false)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if !told.change({ was in defer { was = true }; return was }) { reply.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): if !told.change({ was in defer { was = true }; return was }) { reply.resume(throwing: error) }
                case .cancelled: if !told.change({ was in defer { was = true }; return was }) { reply.resume(throwing: CancellationError()) }
                default: break
                }
            }
            listener.start(queue: .main)
        }
    }

    func close() { listener.cancel() }

    private func read(_ connection: NWConnection, _ sofar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, ended, error in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                let all = sofar + (data ?? Data())
                if let request = Webhook.Request(all) { self.visited(connection, request) }
                else if all.count > 32_768 || ended || error != nil { connection.cancel() }
                else { self.read(connection, all) }
            } }
        }
    }

    private func visited(_ connection: NWConnection, _ request: Webhook.Request) {
        let parts = URLComponents(string: "http://127.0.0.1" + request.path)
        let right = request.method == "GET" && parts?.path == "/auth/callback"
        let words = right ? tr("Done. You can go back to Orbit.", "Fertig. Du kannst zurück zu Orbit.") : "Not found"
        let page = Data("<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><body style='background:#000;color:#fff;font:20px system-ui;padding:2em'>\(words)".utf8)
        let head = "HTTP/1.1 \(right ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + page, completion: .contentProcessed { _ in connection.cancel() })
        guard right else { return }
        onAnswer(Dictionary((parts?.queryItems ?? []).map { ($0.name, ($0.value ?? "").replacingOccurrences(of: "+", with: " ")) }, uniquingKeysWith: { a, _ in a }))
        onAnswer = { _ in }
    }
}

/// ChatGPT through the person's own plan: OpenAI's Responses API with the token from `ChatGPTLogin`.
/// https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference
final class ChatGPTAI: ModelAI {
    let searches = true
    let login: ChatGPTLogin
    private let settings: Settings
    private let base: URL

    init(settings: Settings, login: ChatGPTLogin, base: URL = URL(string: "https://api.openai.com/v1/")!) { self.settings = settings; self.login = login; self.base = base }

    var problem: String? { login.account?.usable == true ? nil : tr("Sign in with ChatGPT in Settings", "Melde dich in den Einstellungen mit ChatGPT an") }

    static func words(_ code: Int, _ body: String) -> String {
        if body.contains("usage_limit_exceeded") { return tr("Your ChatGPT limit is reached. See chatgpt.com/settings/usage", "Dein ChatGPT-Limit ist erreicht. Siehe chatgpt.com/settings/usage") }
        if body.contains("user_not_eligible") { return tr("ChatGPT doesn't allow this for your account or workspace", "ChatGPT erlaubt das für dein Konto oder deinen Arbeitsbereich nicht") }
        if code == 401 { return tr("ChatGPT didn't accept the sign-in. Sign in again in Settings", "ChatGPT hat die Anmeldung abgelehnt. Melde dich in den Einstellungen neu an") }
        if code == 403 { return "ChatGPT: " + (Refused.reason(body).isEmpty ? tr("not allowed", "nicht erlaubt") : Refused.reason(body)) }
        return Refused.words("ChatGPT", code, body)
    }

    func models() async throws -> [AIModel] {
        try await Wire.get(base.appending(path: "models"), ["Authorization": "Bearer \(login.access())"], words: Self.words).list("models")
            .filter { $0.string("visibility") == "list" }.map { AIModel(id: $0.string("slug"), name: $0.string("display_name")) }
    }

    func talk(_ brief: Brief) -> any TextTalk { Talk(self, brief) }

    /// The answer's items, exactly as they have to be sent back later (OpenAI keeps none of it).
    struct Reader {
        private(set) var items: [[String: Any]] = []
        private(set) var finished = false

        mutating func take(_ event: [String: Any]) throws -> String? {
            switch event.string("type") {
            case "response.output_text.delta": return event["delta"] as? String
            case "response.output_item.done": if let item = event.object("item") { items.append(item) }
            case "response.completed": finished = true
            case "response.failed", "error":
                let error = event.object("response")?.object("error") ?? event.object("error") ?? event
                throw Refused(code: 0, body: JSON.text(["error": error]), words: ChatGPTAI.words(0, JSON.text(["error": error])))
            case "response.incomplete": throw OrbitError(tr("ChatGPT stopped halfway", "ChatGPT hat mittendrin aufgehört"))
            default: break
            }
            return nil
        }

        var calls: [ToolCall] {
            items.filter { $0.string("type") == "function_call" }.map { ToolCall(id: $0.string("call_id"), name: $0.string("name"), args: JSON.object($0.string("arguments")) ?? [:]) }
        }
    }

    private final class Talk: TextTalk {
        private let ai: ChatGPTAI, brief: Brief
        private var history: [[String: Any]] = []
        init(_ ai: ChatGPTAI, _ brief: Brief) { self.ai = ai; self.brief = brief }

        func add(_ text: String, photos: [Data]) {
            history.append(["type": "message", "role": "user", "content": photos.map { ["type": "input_image", "image_url": "data:image/jpeg;base64," + $0.base64EncodedString()] }
                + [["type": "input_text", "text": text]]])
        }
        func add(_ results: [(call: ToolCall, text: String)], photos: [Data]) {
            history += results.map { ["type": "function_call_output", "call_id": $0.call.id, "output": $0.text] }
            if !photos.isEmpty { add("(The picture you asked for.)", photos: photos) }
        }

        func reply(_ each: (TextPiece) -> Void) async throws -> [ToolCall] {
            if let problem = ai.problem { throw OrbitError(problem) }
            if ai.settings.chatGPTModel.isEmpty {
                guard let first = try await ai.models().first else { throw OrbitError(tr("ChatGPT offers no model for this account", "ChatGPT bietet für dieses Konto kein Modell an")) }
                ai.settings.chatGPTModel = first.id
            }
            // On a person's plan, tools have to come grouped
            var tools: [[String: Any]] = brief.tools.isEmpty ? [] : [["type": "namespace", "name": "orbit", "description": "The iPhone you live in: your eyes, neck, memory, timers, music and more.",
                "tools": brief.tools.map { ["type": "function", "name": $0.name, "description": $0.about, "parameters": $0.schema, "strict": false] as [String: Any] }]]
            if brief.webSearch { tools.append(["type": "web_search"]) }
            var body: [String: Any] = ["model": ai.settings.chatGPTModel, "input": history, "store": false, "stream": true, "reasoning": ["effort": "low"]]
            if !brief.instructions.isEmpty { body["instructions"] = brief.instructions + ToolSpec.spoken }
            if !tools.isEmpty { body["tools"] = tools }

            var reader = Reader(), renewed = false
            for _ in 0..<4 {
                do {
                    let request = Wire.post(ai.base.appending(path: "responses"), ["Authorization": "Bearer \(try await ai.login.access(fresh: renewed))", "Accept": "text/event-stream"], body)
                    try await Wire.lines(request, words: ChatGPTAI.words) { line in
                        if let event = Wire.event(line), let text = try reader.take(event) { each(.text(text)) }
                    }
                    break
                } catch let error as Refused where error.code == 401 && !renewed {
                    renewed = true
                } catch let error as Refused where error.code == 400 {
                    // Not every model takes everything; the server names what it didn't like
                    let wrong = JSON.object(error.body)?.object("error")?.string("param") ?? ""
                    if wrong.hasPrefix("reasoning"), body["reasoning"] != nil { body["reasoning"] = nil }
                    else if wrong.hasPrefix("tools"), tools.last?.string("type") == "web_search" { tools.removeLast(); body["tools"] = tools.isEmpty ? nil : tools }
                    else { throw error }
                }
            }
            try Task.checkCancellation()
            guard reader.finished else { throw URLError(.networkConnectionLost) }
            history += reader.items
            return reader.calls
        }
    }
}
