import AVFoundation
import Foundation
import MediaPlayer
import SwiftUI

/// Music, as far as iOS lets an app: Orbit's own radio and soundscapes, and the Music app (its library and
/// whatever it's playing). iOS doesn't let apps see or steer other music apps, or change the system volume.
final class MusicControl {
    enum Source { case none, radio, sounds, app }
    private(set) var source = Source.none
    private(set) var title = ""
    private(set) var artist = ""
    private(set) var color: Color?
    private(set) var stopAt: Date?
    var onSong: (_ title: String, _ artist: String) -> Void = { _, _ in }

    private let settings: Settings
    private let memory: MemoryStore
    private let audio: AudioHub
    private let radio = Radio()
    private var soundscape = ""
    private var soundsPaused = false
    private var duckLevel = 1.0, fade = 1.0, duckTarget = 1.0
    private var ramp: Task<Void, Never>?
    private var watching: [Task<Void, Never>] = []

    init(settings: Settings, memory: MemoryStore, audio: AudioHub) {
        self.settings = settings
        self.memory = memory
        self.audio = audio
        radio.onStarted = { [weak self] name in self?.started(name, "radio", .radio) }
    }

    // MARK: The Music app

    static var allowed: Bool { MPMediaLibrary.authorizationStatus() == .authorized }
    private var app: MPMusicPlayerController { .systemMusicPlayer }

    /// Asked only when you switch it on, or ask for something from your library.
    func askPermission() async -> Bool {
        let ok = await withCheckedContinuation { reply in Self.ask { reply.resume(returning: $0) } }
        if ok { watchApp() }
        return ok
    }
    private nonisolated static func ask(_ done: @escaping @Sendable (Bool) -> Void) {
        MPMediaLibrary.requestAuthorization { done($0 == .authorized) }
    }

    func watchApp() {
        guard Self.allowed, watching.isEmpty else { return }
        app.beginGeneratingPlaybackNotifications()
        let center = NotificationCenter.default
        for name in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange, .MPMusicPlayerControllerPlaybackStateDidChange] {
            watching.append(Task { [weak self] in for await _ in center.notifications(named: name).map({ _ in () }) { self?.readApp() } })
        }
        readApp()
    }

    private var appPlaying: Bool { Self.allowed && app.playbackState == .playing }

    private func readApp() {
        guard appPlaying, let item = app.nowPlayingItem else { if source == .app && !appPlaying { return }; return }
        if source == .radio || source == .sounds { stopOwn() }
        let new = item.title ?? "", by = item.artist ?? item.albumArtist ?? ""
        guard !new.isEmpty, new != title || by != artist || source != .app else { return }
        color = item.artwork?.image(at: CGSize(width: 32, height: 32)).flatMap(Self.mainColor)
        started(new, by, .app)
    }

    private func started(_ title: String, _ artist: String, _ source: Source) {
        self.title = title
        self.artist = artist
        self.source = source
        if source == .radio { color = Radio.color(radio.mood) }
        if settings.musicMemory { memory.played(title, by: artist, focusing: settings.focusing()) }
        onSong(title, artist)
    }

    // MARK: What it can do

    var playing: Bool {
        switch source {
        case .none: false
        case .radio: radio.playing
        case .sounds: !soundsPaused
        case .app: appPlaying
        }
    }

    func play(_ query: String) async -> String {
        if MPMediaLibrary.authorizationStatus() == .notDetermined { _ = await askPermission() }
        if Self.allowed, let found = Self.search(query) {
            stopOwn()
            app.setQueue(with: found.items)
            app.play()
            return "Playing \(found.what) from their music library"
        }
        let result = await playRadio(query)
        return result + (result.hasPrefix("Playing") ? ". (It isn't in the music library on this iPhone, so it's the radio: it can't pick specific songs.)" : "")
    }

    private static func search(_ query: String) -> (items: MPMediaItemCollection, what: String)? {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        func find(_ base: MPMediaQuery, _ property: String) -> [MPMediaItem] {
            base.addFilterPredicate(MPMediaPropertyPredicate(value: words, forProperty: property, comparisonType: .contains))
            return base.items ?? []
        }
        let lists: [(MPMediaQuery, String, String)] = [
            (.playlists(), MPMediaPlaylistPropertyName, "playlist"), (.artists(), MPMediaItemPropertyArtist, "artist"),
            (.albums(), MPMediaItemPropertyAlbumTitle, "album"), (.songs(), MPMediaItemPropertyTitle, "song")
        ]
        for (base, property, kind) in lists {
            let items = find(base, property)
            if !items.isEmpty { return (MPMediaItemCollection(items: kind == "artist" ? items.shuffled() : items), "the \(kind) \"\(words)\"") }
        }
        return nil
    }

    func playRadio(_ what: String) async -> String {
        endSounds()
        if appPlaying { app.pause() }
        return await radio.play(what)
    }

    func playSounds(_ what: String) -> String {
        radio.stop()
        if appPlaying { app.pause() }
        soundscape = Soundscape.match(what)
        soundsPaused = false
        audio.startScape(soundscape)
        applyVolume()
        color = Radio.color(String(soundscape.split(separator: " ")[0]))
        started(soundscape.prefix(1).uppercased() + soundscape.dropFirst() + (soundscape.hasSuffix("noise") ? "" : " sounds"), "Orbit sounds", .sounds)
        return "Playing \(soundscape) (made by Orbit, no internet needed)"
    }

    private func endSounds() { if source == .sounds { audio.endScape(); soundscape = "" } }
    private func stopOwn() { radio.stop(); endSounds(); if source != .app { source = .none } }

    @discardableResult func control(_ action: String) -> String {
        switch action {
        case "louder", "quieter":
            settings.soundscapeVolume = (settings.soundscapeVolume + (action == "louder" ? 0.2 : -0.2)).clamped(to: 0.1...1)
            applyVolume()
            return source == .app ? "You can't change the Music app's volume on an iPhone: they can use the side buttons." : "Done: \(action)"
        case "like":
            guard source != .none else { return "Nothing is playing to like" }
            if let last = memory.music().first(where: { $0.title == title }) { last.liked = true; memory.save() }
            return "Noted: they like \(title)"
        default: break
        }
        guard source != .none || appPlaying || Self.allowed && app.nowPlayingItem != nil else { return "Nothing is playing" }
        switch (source, action) {
        case (.radio, "pause"): radio.pause()
        case (.radio, "resume"): radio.resume()
        case (.radio, "next"), (.radio, "previous"): radio.next(back: action == "previous")
        case (.sounds, "pause"): soundsPaused = true; applyVolume()
        case (.sounds, "resume"): soundsPaused = false; applyVolume()
        case (.sounds, "next"), (.sounds, "previous"):
            let i = Soundscape.names.firstIndex(of: soundscape) ?? 0, n = Soundscape.names.count
            _ = playSounds(Soundscape.names[(i + (action == "next" ? 1 : n - 1)) % n])
        case (_, "pause"): app.pause()
        case (_, "resume"): app.play()
        case (_, "next"): app.skipToNextItem()
        case (_, "previous"): app.skipToPreviousItem()
        default: return "Unknown action"
        }
        return "Done: \(action)"
    }

    func pauseNow() {
        if playing { control("pause") }
        stopAt = nil
        fade = 1
        applyVolume()
    }

    func describe() -> String {
        switch source {
        case .none: "Nothing is playing"
        case .radio: "\(playing ? "Playing" : "Paused") internet radio: \(title)"
        case .sounds: "\(playing ? "Playing" : "Paused") Orbit's soundscape: \(title)"
        case .app: "\(playing ? "Playing" : "Paused") in the Music app: \"\(title)\" by \(artist)"
        }
    }

    // MARK: Volume, ducking and the sleep timer

    private func applyVolume() {
        let level = duckLevel * fade * settings.soundscapeVolume
        radio.volume = level
        audio.setScape(level: soundsPaused ? 0 : level)
    }

    /// Way down while you talk, and back up over about a second.
    func duck(_ on: Bool) {
        let target = on && settings.musicDuck ? 0.12 : 1
        guard target != duckTarget else { return }
        duckTarget = target
        ramp?.cancel()
        ramp = Task {
            while abs(duckLevel - target) > 0.01, !Task.isCancelled {
                duckLevel += (target - duckLevel) * (target < duckLevel ? 0.45 : 0.12)
                applyVolume()
                try? await Task.sleep(for: .milliseconds(40))
            }
            if !Task.isCancelled { duckLevel = target; applyVolume() }
        }
    }

    func sleepTimer(minutes: Double) -> String {
        fade = 1
        applyVolume()
        guard minutes > 0 else { stopAt = nil; return "Sleep timer off" }
        stopAt = .now.addingTimeInterval(minutes * 60)
        return "The music will fade out and stop in \(Int(minutes)) minutes"
    }

    /// The eyes dim over the timer's last 5 minutes.
    func sleepDim(_ now: Date = .now) -> Double {
        guard let stopAt else { return 1 }
        return 0.4 + 0.6 * (stopAt.timeIntervalSince(now) / 300).clamped(to: 0...1)
    }

    func tick(_ now: Date = .now) {
        guard let stopAt else { return }
        let left = stopAt.timeIntervalSince(now)
        if left <= 0 { pauseNow() } else if left < 30 { fade = left / 30; applyVolume() }
    }

    // MARK: What they like

    private func top(_ plays: [PlayedMusic]) -> [String] {
        Dictionary(grouping: plays.filter { !["", "radio", "Orbit sounds"].contains($0.artist) }, by: \.artist)
            .sorted { $0.value.count > $1.value.count }.prefix(3).map(\.key)
    }

    func summary() -> String {
        guard settings.musicMemory else { return "" }
        let plays = memory.music()
        guard plays.count >= 5 else { return "" }
        var parts: [String] = []
        if !top(plays).isEmpty { parts.append("Music they play most: \(top(plays).joined(separator: ", ")).") }
        let focus = top(plays.filter(\.focusing))
        if !focus.isEmpty { parts.append("While focusing they often play \(focus.joined(separator: ", ")).") }
        let liked = plays.filter(\.liked).prefix(5).map { "\"\($0.title)\"" }
        if !liked.isEmpty { parts.append("They said they like \(liked.joined(separator: ", ")).") }
        return parts.joined(separator: " ")
    }

    func focusFavourite() -> String? {
        let plays = memory.music().filter(\.focusing)
        return top(plays).first ?? Dictionary(grouping: plays, by: \.title).max { $0.value.count < $1.value.count }?.key
    }

    func isFavourite(_ artist: String) -> Bool {
        let plays = memory.music()
        return top(plays).contains(artist) && plays.filter { $0.artist == artist }.count >= 3
    }

    /// The cover's main colour; nil if it's mostly grey (the eyes keep their own colours).
    static func mainColor(_ art: UIImage) -> Color? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let image = art.cgImage, let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var bins = [Double](repeating: 0, count: 12), hues = bins, sats = bins
        for i in 0..<side * side {
            let c = UIColor(red: Double(pixels[i * 4]) / 255, green: Double(pixels[i * 4 + 1]) / 255, blue: Double(pixels[i * 4 + 2]) / 255, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            let weight = s * b
            guard weight >= 0.15 else { continue }
            let bin = min(Int(h * 12), 11)
            bins[bin] += weight; hues[bin] += h * weight; sats[bin] += s * weight
        }
        guard let best = bins.indices.max(by: { bins[$0] < bins[$1] }), bins[best] >= 8 else { return nil }
        return Color(hue: hues[best] / bins[best], saturation: min(sats[best] / bins[best] * 1.15, 1), brightness: 1)
    }
}
