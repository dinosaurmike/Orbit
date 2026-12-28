import AVFoundation
import Foundation

/// Orbit's own little sounds, all made in code when the app starts (no audio files), so they share one
/// soft, glassy character that matches the holographic eyes.
///
/// Its sound signature: three notes, up a fifth then down a third (G, D, B). Ported from Sounds.kt.
nonisolated enum Sound: CaseIterable, Sendable {
    case whoosh, chirp, listen, end, think, sigh, yawn, chime, timer, startle, blip, sneeze, hiccup
    case stretch, twinkle, purr
    // Coding agents, in the same three notes: finished, waiting for you, something failed
    case agentDone, agentWaiting, agentFailed
}

nonisolated struct SoundMaker {
    static let rate = 44_100.0
    private static let motif: [Double] = [784, 1174.7, 987.8]
    // Partials (frequency ratio, strength): glass is pure and bright; bell is a little metallic
    private static let glass: [(Double, Double)] = [(1, 1), (2, 0.2), (3, 0.06)]
    private static let bell: [(Double, Double)] = [(1, 1), (2, 0.35), (2.76, 0.25), (5.4, 0.08)]

    private var buffer: [Double]
    private var seed: UInt64 = 0x2545_F491_4F6C_DD1D

    private init(seconds: Double) { buffer = [Double](repeating: 0, count: Int((seconds + 0.3) * Self.rate)) }

    static func make(_ sound: Sound) -> [Float] {
        func build(_ seconds: Double, _ fill: (inout SoundMaker) -> Void) -> [Float] {
            var maker = SoundMaker(seconds: seconds)
            fill(&maker)
            return maker.finished()
        }
        let m = motif
        switch sound {
        case .whoosh: return build(1.6) {
            $0.noise(0, 1.5, amp: 0.22, cutoff: { $0 < 0.45 ? 200 + 900 * ($0 / 0.45) : 1100 - 750 * (($0 - 0.45) / 0.55) },
                     shape: { pow(sin(.pi * $0), 2) })
            for (i, f) in m.enumerated() { $0.tone(0.85 + Double(i) * 0.14, 0.6, f, f, 0.03, tau: 0.35, bell, attack: 0.02) }
        }
        case .chirp: return build(0.45) {
            $0.tone(0, 0.14, m[0], m[0] * 1.08, 0.22, tau: 0.08)
            $0.tone(0.1, 0.25, m[1], m[1] * 1.04, 0.2, tau: 0.1)
        }
        case .listen: return build(0.25) { $0.tone(0, 0.2, m[0], m[1], 0.2, tau: 0.1) }
        case .end: return build(0.3) { $0.tone(0, 0.25, m[2], m[0], 0.18, tau: 0.12) }
        case .think: return build(0.9) {
            for (i, f) in [2093.0, 2637, 3136].enumerated() { $0.tone(Double(i) * 0.09, 0.6, f, f, 0.05, tau: 0.3, bell) }
        }
        case .sigh: return build(1.5) {
            $0.noise(0, 1.4, amp: 0.2, cutoff: { 1400 - 1100 * $0 }, shape: { $0 < 0.25 ? $0 / 0.25 : 1 - ($0 - 0.25) / 0.75 })
            $0.tone(0.05, 1.2, 520, 260, 0.06, tau: 0.6)
        }
        case .yawn: return build(1.5) {
            $0.tone(0, 0.5, 300, 480, 0.08, tau: 1, attack: 0.15)
            $0.tone(0.45, 0.95, 480, 260, 0.08, tau: 0.5, attack: 0.05)
            $0.noise(0.1, 1.2, amp: 0.08, cutoff: { 900 - 500 * $0 }, shape: { sin(.pi * $0) })
        }
        case .chime: return build(2) {
            for (i, f) in m.enumerated() { $0.tone(Double(i) * 0.26, 1.3, f, f, 0.18, tau: 0.85, bell) }
        }
        case .timer: return build(2) {
            for (i, f) in (m + [1568]).enumerated() { $0.tone(Double(i) * 0.15, 1.2, f, f, 0.16, tau: 0.75, bell) }
        }
        case .startle: return build(0.4) {
            $0.tone(0, 0.14, 520, 1100, 0.09, tau: 0.12, attack: 0.025)
            $0.tone(0.12, 0.2, 1100, 880, 0.06, tau: 0.12, attack: 0.02)
        }
        case .blip: return build(0.3) {
            $0.tone(0, 0.09, 1200, 1200, 0.08, tau: 0.06, attack: 0.02)
            $0.tone(0.1, 0.1, 1500, 1500, 0.08, tau: 0.07, attack: 0.02)
        }
        case .sneeze: return build(1) {
            $0.tone(0, 0.22, 420, 560, 0.05, tau: 0.3, attack: 0.06)
            $0.tone(0.3, 0.26, 470, 680, 0.055, tau: 0.3, attack: 0.06)
            $0.noise(0.66, 0.3, amp: 0.14, cutoff: { 1400 - 800 * $0 }, shape: { $0 < 0.2 ? $0 / 0.2 : 1 - ($0 - 0.2) / 0.8 })
            $0.tone(0.68, 0.25, 760, 380, 0.05, tau: 0.12, attack: 0.03)
        }
        case .hiccup: return build(0.2) { $0.tone(0, 0.1, 640, 900, 0.07, tau: 0.07, attack: 0.02) }
        case .stretch: return build(0.8) {
            $0.tone(0, 0.35, 350, 820, 0.07, tau: 1, attack: 0.08)
            $0.tone(0.33, 0.35, 820, 560, 0.07, tau: 0.3)
        }
        case .purr: return build(1.8) {
            // Breathy noise (pitched where a phone speaker can play it) fluttering about 23 times a second
            $0.noise(0, 1.7, amp: 0.2, cutoff: { _ in 420 }, shape: { sin(.pi * $0) * (0.55 + 0.45 * sin($0 * 1.7 * 23 * 2 * .pi)) })
            $0.tone(0, 1.7, 210, 200, 0.025, tau: 3, attack: 0.3)
        }
        case .twinkle: return build(0.7) {
            $0.tone(0, 0.45, 2637, 2637, 0.05, tau: 0.25, bell)
            $0.tone(0.1, 0.45, 3520, 3520, 0.04, tau: 0.25, bell)
        }
        case .agentDone: return build(1.2) {   // up and home: finished
            $0.tone(0, 0.7, m[0], m[0], 0.13, tau: 0.4, bell)
            $0.tone(0.14, 0.9, m[1], m[1], 0.13, tau: 0.5, bell)
        }
        case .agentWaiting: return build(1.4) {  // left hanging, like a question
            $0.tone(0, 0.6, m[2], m[2], 0.13, tau: 0.35, bell)
            $0.tone(0.2, 0.6, m[2], m[2], 0.13, tau: 0.35, bell)
            $0.tone(0.4, 0.9, m[1], m[1] * 1.03, 0.14, tau: 0.5, bell)
        }
        case .agentFailed: return build(1.2) {  // a soft step down
            $0.tone(0, 0.6, m[0], m[0], 0.13, tau: 0.35, bell)
            $0.tone(0.2, 0.9, 587.3, 554.4, 0.14, tau: 0.5, bell)
        }
        }
    }

    /// A hint of room (many small reflections that blur into a soft tail), the top end softened, then
    /// rounded off rather than clipped.
    private func finished() -> [Float] {
        var out = buffer
        for (delay, gain) in [(0.023, 0.1), (0.037, 0.08), (0.053, 0.07), (0.071, 0.055), (0.097, 0.04), (0.131, 0.03), (0.173, 0.02)] {
            let d = Int(delay * Self.rate)
            for i in d..<out.count { out[i] += buffer[i - d] * gain }
        }
        var smooth = 0.0
        return out.map { value in
            smooth += 0.45 * (value - smooth)
            return Float(tanh(smooth * 1.2) * 0.9)
        }
    }

    /// A note gliding from one pitch to another: quick fade-in, then dying away.
    private mutating func tone(_ at: Double, _ length: Double, _ from: Double, _ to: Double, _ amp: Double, tau: Double,
                               _ partials: [(Double, Double)] = SoundMaker.glass, attack: Double = 0.015) {
        let start = Int(at * Self.rate)
        var phases = [Double](repeating: 0, count: partials.count)
        for i in 0..<Int(length * Self.rate) where start + i < buffer.count {
            let t = Double(i) / Self.rate
            let freq = from * pow(to / from, t / length)
            let envelope = min(1, t / attack) * max(min(1, (length - t) / 0.01), 0)
            var v = 0.0
            for (k, (ratio, gain)) in partials.enumerated() {
                phases[k] += 2 * .pi * freq * ratio / Self.rate
                v += sin(phases[k]) * gain * exp(-t / (tau / ratio.squareRoot()))   // high partials fade first
            }
            buffer[start + i] += v * amp * envelope
        }
    }

    private mutating func random() -> Double {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
        return Double(seed & 0xFFFFFF) / Double(0xFFFFFF) * 2 - 1
    }

    /// Breathy noise through a sweeping filter. cutoff and shape take 0..1 through the sound.
    private mutating func noise(_ at: Double, _ length: Double, amp: Double, cutoff: (Double) -> Double, shape: (Double) -> Double) {
        let start = Int(at * Self.rate), count = Int(length * Self.rate)
        var low = 0.0, band = 0.0
        for i in 0..<count where start + i < buffer.count {
            let t = Double(i) / Double(count)
            let f = 2 * sin(.pi * cutoff(t).clamped(to: 40...6000) / Self.rate)
            let input = random()
            low += f * band
            band += f * (input - low - 0.7 * band)
            let edge = min(Double(min(i, count - i)) / (0.02 * Self.rate), 1)
            buffer[start + i] += band * amp * shape(t).clamped(to: 0...1) * edge
        }
    }
}
