import Foundation

/// One soundscape's sound, a sample at a time (left, right). Everything is generated from noise and
/// simple tones, gently filtered, so it never repeats and needs no files. Ported from OrbitAudio.kt.
/// Runs on the audio thread: no allocation, no locks.
nonisolated final class Soundscape {
    static let names = ["rain", "storm", "ocean", "wind", "fire", "brown noise", "pink noise", "ambient"]

    /// The soundscape somebody means ("thunder", "waves", "fireplace").
    static func match(_ text: String) -> String {
        let t = text.lowercased()
        for name in names where t.contains(name.split(separator: " ")[0]) { return name }
        let words: [(String, String)] = [
            ("regen", "rain"), ("gewitter", "storm"), ("thunder", "storm"), ("donner", "storm"), ("noise", "pink noise"),
            ("white", "pink noise"), ("rauschen", "pink noise"), ("wave", "ocean"), ("sea", "ocean"), ("meer", "ocean"),
            ("wellen", "ocean"), ("camp", "fire"), ("kamin", "fire"), ("feuer", "fire")
        ]
        return words.first { t.contains($0.0) }?.1 ?? "ambient"
    }

    private enum Kind { case rain, storm, ocean, wind, fire, brown, pink, ambient }
    private struct Drop { var freq = 0.0, phase = 0.0, amp = 0.0, decay = 0.0, pan = 0.0 }

    private let kind: Kind
    private let rate: Double
    private var seed: UInt64 = 0x2545_F491_4F6C_DD1D
    private var pinkL = (0.0, 0.0, 0.0), pinkR = (0.0, 0.0, 0.0)
    private var brownL = 0.0, brownR = 0.0, lowL = 0.0, lowR = 0.0
    private var t = 0.0
    private var drops = [Drop](repeating: Drop(), count: 24)
    private var swell = 0.0, thunder = 0.0, thunderLeft = 0.0
    private static let chords: [[Double]] = [
        [261.6, 329.6, 392.0, 493.9], [220.0, 261.6, 329.6, 493.9], [174.6, 220.0, 261.6, 329.6], [196.0, 246.9, 293.7, 329.6]
    ]
    private let chords = Soundscape.chords
    private var phases = [Double](repeating: 0, count: 16)

    init(_ name: String, rate: Double) {
        self.rate = rate
        kind = switch name {
        case "rain": .rain
        case "storm": .storm
        case "ocean": .ocean
        case "wind": .wind
        case "fire": .fire
        case "brown noise": .brown
        case "pink noise": .pink
        default: .ambient
        }
    }

    private func white() -> Double {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
        return Double(seed & 0xFFFFFF) / Double(0xFFFFFF) * 2 - 1
    }

    private func pink(_ b: inout (Double, Double, Double)) -> Double {
        let w = white()
        b.0 = 0.997 * b.0 + 0.029591 * w
        b.1 = 0.985 * b.1 + 0.032534 * w
        b.2 = 0.950 * b.2 + 0.048056 * w
        return (b.0 + b.1 + b.2 + 0.05 * w) * 3
    }

    private func brown(_ previous: Double) -> Double { (previous + 0.02 * white()) / 1.02 }

    /// Lets the filters follow pink noise, one per ear so it sounds wide.
    private func soften(_ amount: Double) {
        lowL += amount * (pink(&pinkL) - lowL)
        lowR += amount * (pink(&pinkR) - lowR)
    }

    private func addDrop(_ low: Double, _ high: Double, amp: Double, decay: Double) {
        var quietest = 0
        for i in 1..<drops.count where drops[i].amp < drops[quietest].amp { quietest = i }
        drops[quietest] = Drop(freq: low + (high - low) * (white() * 0.5 + 0.5), phase: 0, amp: amp,
                               decay: exp(-1 / (decay * rate)), pan: white() * 0.5 + 0.5)
    }

    private func dropsOut() -> (Double, Double) {
        var l = 0.0, r = 0.0
        for i in drops.indices where drops[i].amp >= 0.0005 {
            drops[i].phase += 2 * .pi * drops[i].freq / rate
            let v = sin(drops[i].phase) * drops[i].amp
            drops[i].amp *= drops[i].decay
            l += v * (1 - drops[i].pan)
            r += v * drops[i].pan
        }
        return (l, r)
    }

    func next() -> (Double, Double) {
        t += 1
        let seconds = t / rate
        let chance = white() * 0.5 + 0.5
        switch kind {
        case .rain, .storm:
            let heavy = kind == .storm ? 1.6 : 1
            soften(0.25)
            if chance < 60 * heavy / rate { addDrop(900, 3800, amp: 0.05 + 0.07 * (white() * 0.5 + 0.5), decay: 0.012) }
            let d = dropsOut()
            var l = lowL * 0.22 * heavy + d.0, r = lowR * 0.22 * heavy + d.1
            if kind == .storm {   // now and then, distant thunder rolling in and out
                if thunderLeft <= 0 && white() * 0.5 + 0.5 < 1 / (35 * rate) { thunderLeft = rate * 6 }
                if thunderLeft > 0 {
                    thunderLeft -= 1
                    let p = 1 - thunderLeft / (rate * 6)
                    brownL = brown(brownL)
                    thunder += 0.05 * (brownL - thunder)
                    let roll = thunder * 6 * sin(.pi * p) * (0.6 + 0.4 * sin(p * 23))
                    l += roll
                    r += roll
                }
            }
            return (l, r)
        case .ocean:   // a swell of noise every 8-ish seconds, brighter as each wave breaks
            let wave = sin(2 * .pi * seconds / 8.5) * 0.5 + 0.5
            swell += 0.0002 * (wave * wave - swell)
            soften(0.02 + 0.18 * swell)
            let loud = 0.08 + 0.3 * swell
            return (lowL * loud, lowR * loud)
        case .wind:    // slowly wandering loudness and pitch
            swell += 0.001 * (sin(seconds * 0.31) * sin(seconds * 0.17 + 1) * 0.5 + 0.5 - swell)
            soften(0.01 + 0.05 * swell)
            let loud = 0.09 + 0.25 * swell
            return (lowL * loud, lowR * loud)
        case .fire:    // a low warm rumble, a soft hiss, crackles and pops
            brownL = brown(brownL)
            brownR = brown(brownR)
            if chance < 9 / rate { addDrop(1500, 5000, amp: 0.08 + 0.12 * (white() * 0.5 + 0.5), decay: 0.002) }
            if chance > 1 - 0.6 / rate { addDrop(300, 700, amp: 0.25, decay: 0.006) }
            let d = dropsOut()
            let flicker = 0.7 + 0.3 * sin(seconds * 1.3) * sin(seconds * 0.7)
            return (brownL * 4.5 * flicker + white() * 0.01 + d.0, brownR * 4.5 * flicker + white() * 0.01 + d.1)
        case .brown:
            brownL = brown(brownL)
            brownR = brown(brownR)
            return (brownL * 3.5, brownR * 3.5)
        case .pink:
            return (pink(&pinkL) * 0.2, pink(&pinkR) * 0.2)
        case .ambient:  // slow, soft chords drifting from one to the next, with a breath of air
            let position = seconds / 16
            let index = Int(position)
            let blend = max(position - Double(index) - 0.75, 0) / 0.25
            var l = 0.0, r = 0.0
            for c in 0...1 {
                let gain = c == 0 ? 1 - blend : blend
                if gain <= 0 { continue }
                let which = (index + c) % 4
                // Each chord keeps its own oscillators, so nothing clicks when the next one takes over
                let bank = (index + c) % 2 * 8
                for k in 0..<4 {
                    let f = chords[which][k], slot = bank + k * 2, n = Double(k)
                    phases[slot] = (phases[slot] + 2 * .pi * f / rate).truncatingRemainder(dividingBy: 2 * .pi)
                    phases[slot + 1] = (phases[slot + 1] + 2 * .pi * f * 1.003 / rate).truncatingRemainder(dividingBy: 2 * .pi)
                    let v = (sin(phases[slot]) + sin(phases[slot + 1])) * 0.09 * gain * (0.75 + 0.25 * sin(seconds * (0.21 + n * 0.07)))
                    l += v * (1 - n * 0.15)
                    r += v * (0.55 + n * 0.15)
                }
            }
            soften(0.02)
            return (l + lowL * 0.08, r + lowL * 0.08)
        }
    }
}
