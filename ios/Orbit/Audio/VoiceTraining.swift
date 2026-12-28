import Foundation
import Observation

/// "Teach it your voice": you say its name ten times; for each, Orbit notes how sure its ear was. Then it
/// sets how sure the ear must be to answer YOU: never below a safe floor (so other sounds don't wake it) and
/// never stricter than the standard. Only the scores are used; nothing is recorded.
@Observable final class VoiceTraining {
    static let standard = 0.5, lowest = 0.3, takesNeeded = 10
    private(set) var ready = false        // the ear has warmed up (about 2 seconds)
    private(set) var scores: [Double] = []
    var done: Bool { scores.count >= Self.takesNeeded }
    var threshold: Double { Self.personal(scores) }

    @ObservationIgnored private var inTake = false
    @ObservationIgnored private var peak = 0.0
    @ObservationIgnored private var quiet = 0
    @ObservationIgnored private var loud = 0
    @ObservationIgnored private var length = 0
    @ObservationIgnored private var latest = 0.0

    /// Each 50 ms of sound, with the ear's newest score (nil when there's no new one).
    func feed(level: Double, score: Double?) {
        guard !done else { return }
        if let score { latest = score; ready = true }
        guard ready else { return }
        let talking = level > 0.08
        if !inTake && talking { inTake = true; peak = 0; quiet = 0; loud = 0; length = 0 }
        guard inTake else { return }
        peak = max(peak, latest)
        length += 50
        quiet = talking ? 0 : quiet + 50
        if talking { loud += 50 }
        // The ear's score peaks just after the name ends, so a take ends after 0.6 s of quiet
        if quiet >= 600 || length >= 3000 {
            inTake = false
            if loud >= 200 { scores.append(peak) }   // a word, not a click
        }
    }

    /// Low enough for four in five of your takes to clear it with room to spare.
    static func personal(_ scores: [Double]) -> Double {
        guard !scores.isEmpty else { return standard }
        let sorted = scores.sorted()
        return (sorted[min(Int(Double(sorted.count) * 0.2), sorted.count - 1)] * 0.8).clamped(to: lowest...standard)
    }
}
