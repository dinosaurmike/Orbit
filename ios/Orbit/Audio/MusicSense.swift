import Foundation

/// Notices music playing nearby and finds its beat, so the eyes (and head) can bob along. Entirely on
/// the phone, from the loudness of the microphone sound: nothing is recorded or sent anywhere. Speech
/// has no steady beat, so it doesn't count as music. Ported from MusicSense.kt.
nonisolated final class MusicSense: @unchecked Sendable {   // `listen` runs on the microphone's queue; results are locked
    struct Beat: Sendable { var playing = false; var period = 50; var lastBeat = 0.0 }
    private let result = Shared(Beat())
    private let clock: @Sendable () -> Double

    private static let rate = 100                    // loudness readings per second
    private var history = [Float](repeating: 0, count: 600)
    private var filled = 0, write = 0, sinceCheck = 0
    private var lastLoudness: Float = 0, level: Float = 0
    private var confidentSince: Double?

    init(clock: @escaping @Sendable () -> Double = { uptime() }) { self.clock = clock }

    /// Each 50 ms of microphone sound (16-bit, 16 kHz).
    func listen(_ samples: [Int16]) {
        var start = 0
        while start + 160 <= samples.count {
            var sum: Float = 0
            for i in start..<start + 160 { let s = Float(samples[i]); sum += s * s }
            let loudness = log1p(sum / 160)          // on a log scale, like ears
            history[write] = max(0, loudness - lastLoudness)
            lastLoudness = loudness
            level += (loudness - level) * 0.01
            write = (write + 1) % history.count
            filled = min(filled + 1, history.count)
            sinceCheck += 1
            start += 160
        }
        if sinceCheck >= Self.rate / 2 && filled == history.count {
            sinceCheck = 0
            findBeat()
        }
    }

    /// The steadiest repeat between 60 and 180 beats a minute, and where the beats fall.
    private func findBeat() {
        let n = history.count
        let ordered = Array(history[write...] + history[..<write])   // oldest first
        let mean = ordered.reduce(0, +) / Float(n)
        let x = ordered.map { $0 - mean }
        let zero = x.reduce(0) { $0 + $1 * $1 }
        guard zero > 0 else { return }
        var bestLag = 0, best: Float = 0
        for lag in Self.rate * 60 / 180...Self.rate {
            var c: Float = 0
            for i in lag..<n { c += x[i] * x[i - lag] }
            if c > best { best = c; bestLag = lag }
        }
        let now = clock()
        guard best / zero > 0.3, level > 11, bestLag > 0 else {
            confidentSince = nil
            result.change { $0.playing = false }
            return
        }
        if confidentSince == nil { confidentSince = now }
        var bestOffset = 0, bestSum: Float = -1
        for offset in 0..<bestLag {
            var s: Float = 0, i = n - 1 - offset
            while i >= 0 { s += ordered[i]; i -= bestLag }
            if s > bestSum { bestSum = s; bestOffset = offset }
        }
        result.value = Beat(playing: now - confidentSince! > 3, period: bestLag, lastBeat: now - Double(bestOffset) / Double(Self.rate))
    }

    var playing: Bool { result.value.playing }
    var bpm: Double { 60 * Double(Self.rate) / Double(result.value.period) }

    /// -1..1 over each pair of beats, for swaying side to side; 0 with no music.
    func sway(_ now: Double) -> Double {
        let b = result.value
        guard b.playing else { return 0 }
        let beat = Double(b.period) / Double(Self.rate)
        return sin((now - b.lastBeat).truncatingRemainder(dividingBy: 2 * beat) / beat * .pi)
    }

    /// 0..1: a little pulse on each beat; 0 with no music.
    func pulse(_ now: Double) -> Double {
        let b = result.value
        guard b.playing else { return 0 }
        return exp(-(now - b.lastBeat).truncatingRemainder(dividingBy: Double(b.period) / Double(Self.rate)) / 0.09)
    }
}
