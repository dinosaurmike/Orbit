import AVFoundation
import Foundation
import SwiftUI

/// Internet radio with no account: hand-picked SomaFM stations for moods (listener-supported, no ads),
/// everything else from Radio Browser, a free, open directory. Ported from OrbitAudio.kt.
final class Radio {
    struct Station: Equatable, Sendable { var name: String; var address: String }

    private(set) var station: Station?
    private(set) var mood = ""
    var onStarted: (String) -> Void = { _ in }
    /// 0…1: lowered while you talk, faded by the sleep timer.
    var volume = 1.0 { didSet { player?.volume = Float(volume) } }

    private var stations: [Station] = []
    private var index = 0
    private var player: AVPlayer?
    private var watch: Task<Void, Never>?

    var playing: Bool { player != nil && (player?.rate ?? 0) > 0 }

    private static let curated: [String: [(String, String)]] = [
        "focus": [("groovesalad", "Groove Salad"), ("dronezone", "Drone Zone"), ("deepspaceone", "Deep Space One")],
        "chill": [("groovesalad", "Groove Salad"), ("lush", "Lush"), ("fluid", "Fluid")],
        "lounge": [("secretagent", "Secret Agent"), ("illstreet", "Illinois Street Lounge")],
        "jazz": [("sonicuniverse", "Sonic Universe")],
        "ambient": [("dronezone", "Drone Zone"), ("deepspaceone", "Deep Space One")],
        "80s": [("u80s", "Underground 80s")],
        "electronic": [("beatblender", "Beat Blender"), ("defcon", "DEF CON Radio")],
        "folk": [("folkfwd", "Folk Forward")],
        "christmas": [("christmas", "Christmas Lounge")]
    ]

    /// Words people use → the radio tag to look for. Longer words first, so "techno" isn't lost to "tech".
    private static let tags: [(String, String)] = [
        ("hip hop", "hip hop"), ("concentrate", "focus"), ("electronic", "electronic"), ("classical", "classical"), ("christmas", "christmas"),
        ("weihnacht", "christmas"), ("konzentr", "focus"), ("nachrichten", "news"), ("entspann", "chill"), ("elektro", "electronic"), ("klassik", "classical"),
        ("eighties", "80s"), ("ambient", "ambient"), ("country", "country"), ("reggae", "reggae"), ("lounge", "lounge"), ("techno", "techno"),
        ("arbeit", "focus"), ("lofi", "lofi"), ("lo-fi", "lofi"), ("study", "lofi"), ("lernen", "lofi"), ("focus", "focus"), ("fokus", "focus"),
        ("chill", "chill"), ("relax", "chill"), ("ruhig", "chill"), ("piano", "piano"), ("klavier", "piano"), ("blues", "blues"), ("metal", "metal"),
        ("indie", "indie"), ("latin", "latin"), ("dance", "dance"), ("house", "house"), ("calm", "chill"), ("jazz", "jazz"), ("rock", "rock"),
        ("folk", "folk"), ("soul", "soul"), ("funk", "funk"), ("news", "news"), ("talk", "talk"), ("work", "focus"), ("80s", "80s"), ("80er", "80s"),
        ("70s", "70s"), ("70er", "70s"), ("90s", "90s"), ("90er", "90s"), ("pop", "pop"), ("rap", "hip hop")
    ]

    static func tag(for what: String) -> String { tags.first { what.lowercased().contains($0.0) }?.1 ?? "" }

    static func color(_ mood: String) -> Color? {
        let colors: [String: UInt32] = [
            "focus": 0x7FB8FF, "chill": 0xB794FF, "lofi": 0xB794FF, "jazz": 0xFFB86B, "lounge": 0xFFB86B, "ambient": 0x6BE3FF,
            "classical": 0xFFE3A3, "rain": 0x8FB8FF, "storm": 0x9AA6FF, "ocean": 0x5CD6FF, "fire": 0xFF9A5C, "wind": 0xBFD4E6
        ]
        return colors[mood].map { Color(hex: $0) }
    }

    /// Finds stations and starts the first that works. Only says it's playing when you can hear it.
    func play(_ what: String) async -> String {
        mood = Self.tag(for: what)
        var found = (Self.curated[mood] ?? []).map { Station(name: "SomaFM \($0.1)", address: "https://ice1.somafm.com/\($0.0)-128-mp3") }
        found += mood.isEmpty ? await search("name", what) : await search("tag", mood)
        if found.isEmpty { found = await search("tag", what.lowercased()) }
        guard !found.isEmpty else { return "Couldn't find a radio station for \"\(what)\". Try a genre, like jazz or lofi." }
        stations = found.reduce(into: []) { list, s in if !list.contains(where: { $0.address == s.address }) { list.append(s) } }
        index = 0
        guard await startAny() else { return "None of the radio stations would play just now (the internet may be slow). Say so briefly." }
        return "Playing \(station?.name ?? "the radio") (internet radio, \(mood.isEmpty ? what : mood))"
    }

    private func search(_ field: String, _ value: String) async -> [Station] {
        struct Entry: Decodable { var name: String; var url_resolved: String? }
        for server in ["de1", "at1", "nl1"] {
            var parts = URLComponents(string: "https://\(server).api.radio-browser.info/json/stations/search")!
            parts.queryItems = [field: value.trimmingCharacters(in: .whitespaces), "order": "clickcount", "reverse": "true", "hidebroken": "true", "limit": "40"]
                .map { URLQueryItem(name: $0.key, value: $0.value) }
            var request = URLRequest(url: parts.url!, timeoutInterval: 8)
            request.setValue("Orbit/1.0 (github.com/dinosaurmike/Orbit)", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
                  let list = try? JSONDecoder().decode([Entry].self, from: data) else { continue }
            return list.compactMap { entry in
                let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let address = entry.url_resolved, address.hasPrefix("https://"), !name.isEmpty else { return nil }
                return Station(name: name, address: address)
            }.prefix(12).map { $0 }
        }
        return []
    }

    private func startAny() async -> Bool {
        for _ in 0..<min(stations.count, 6) {
            if await start(stations[index]) { return true }
            index = (index + 1) % stations.count
        }
        stop()
        return false
    }

    private func start(_ next: Station) async -> Bool {
        watch?.cancel()
        player?.pause()
        guard let url = URL(string: next.address) else { return false }
        let fresh = AVPlayer(url: url)
        fresh.volume = Float(volume)
        fresh.play()
        player = fresh
        station = next
        let giveUpAt = uptime() + 7
        while uptime() < giveUpAt {
            try? await Task.sleep(for: .milliseconds(150))
            guard player === fresh else { return false }   // stopped or changed meanwhile
            if fresh.currentItem?.status == .failed { return false }
            if fresh.timeControlStatus == .playing { onStarted(next.name); keepGoing(fresh); return true }
        }
        return false
    }

    /// A stream that drops moves on to the next station.
    private func keepGoing(_ current: AVPlayer) {
        watch = Task { [weak self] in
            var silent = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, player === current else { return }
                silent = current.rate > 0 && current.timeControlStatus != .playing ? silent + 1 : 0
                if current.currentItem?.status == .failed || silent > 12 { index = (index + 1) % stations.count; _ = await startAny(); return }
            }
        }
    }

    func pause() { player?.pause() }
    func resume() { player?.play() }
    func stop() { watch?.cancel(); player?.pause(); player = nil; station = nil }
    func next(back: Bool) {
        guard !stations.isEmpty else { return }
        index = (index + (back ? stations.count - 1 : 1)) % stations.count
        Task { _ = await startAny() }
    }
}
