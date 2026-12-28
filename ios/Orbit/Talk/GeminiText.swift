import Foundation

/// One-off questions to Gemini as text or with photos: the diary, its homework, finding the screen.
final class GeminiText {
    private let settings: Settings
    private var model: String?

    init(settings: Settings) { self.settings = settings }

    private static let base = URL(string: "https://generativelanguage.googleapis.com/v1beta/")!

    private func get(_ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: path, relativeTo: Self.base) else { throw OrbitError("Bad address") }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue(settings.geminiKey, forHTTPHeaderField: "x-goog-api-key")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = JSON.data(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, let json = JSON.object(data) else {
            throw OrbitError(GeminiLive.friendly(code, String(decoding: data.prefix(500), as: UTF8.self), offline: false))
        }
        return json
    }

    /// The newest general "flash" model, whatever Google calls it by now.
    nonisolated static func pick(_ names: [String]) -> String? {
        let skip = ["image", "tts", "audio", "live", "embedding", "vision", "lite"]
        func version(_ name: String) -> Double {
            name.split(separator: "-").compactMap { Double($0) }.first ?? 0
        }
        return names.filter { n in n.contains("flash") && !skip.contains { n.contains($0) } }
            .max { (version($0), $1.count) < (version($1), $0.count) }
    }

    func ask(_ prompt: String, search: Bool = false, photos: [Data] = []) async throws -> String {
        guard !settings.geminiKey.isEmpty else { throw OrbitError(tr("No Gemini API key yet", "Noch kein Gemini-Schlüssel")) }
        if model == nil {
            let listed = try await get("models?pageSize=200").list("models")
                .filter { ($0["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true }
            model = Self.pick(listed.map { $0.string("name") })
        }
        guard let model else { throw OrbitError(tr("Google offers no text model for this key", "Google bietet für diesen Schlüssel kein Textmodell an")) }
        var parts: [[String: Any]] = []
        for (i, photo) in photos.enumerated() {
            parts.append(["text": "Photo \(i + 1):"])
            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": photo.base64EncodedString()]])
        }
        parts.append(["text": prompt])
        var body: [String: Any] = ["contents": [["role": "user", "parts": parts]]]
        if search { body["tools"] = [["googleSearch": [String: Any]()]] }
        let reply = try await get("\(model):generateContent", body: body)
        let text = (reply.list("candidates").first?.object("content")?.list("parts") ?? [])
            .filter { $0.bool("thought") != true }.map { $0["text"] as? String ?? "" }.joined()
        guard !text.isEmpty else { throw OrbitError(tr("Google sent an empty answer", "Google hat leer geantwortet")) }
        return text
    }

    /// Whether a key works, without starting a conversation. nil = fine, otherwise why not.
    static func test(key: String) async -> String? {
        var request = URLRequest(url: URL(string: "models", relativeTo: base)!, timeoutInterval: 15)
        request.setValue(key.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "x-goog-api-key")
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return nil
            case 400, 401, 403: return tr("Google says this key isn't valid", "Google sagt, dieser Schlüssel ist ungültig")
            case let code: return tr("Google answered with error \(code)", "Google antwortete mit Fehler \(code)")
            }
        } catch {
            return tr("Couldn't reach Google: \(error.localizedDescription)", "Google nicht erreichbar: \(error.localizedDescription)")
        }
    }
}
