import Foundation
import Observation

/// Knowing who's who, entirely on this iPhone. Meeting someone ("Orbit, this is Sarah") turns a few looks
/// at their face into numbers; later faces are compared with those. No photos are kept and nothing
/// leaves the phone. Good at telling a household apart; it's not a lock.
@Observable final class People {
    static let close = 0.82, clearly = 0.03

    private(set) var current: String?
    private(set) var meeting: String?
    @ObservationIgnored private(set) var currentAt = -1000.0
    @ObservationIgnored private var samples: [[Float]] = []
    @ObservationIgnored private var known: [(name: String, print: [Float])] = []
    @ObservationIgnored private let memory: MemoryStore
    @ObservationIgnored var onMet: (String) -> Void = { _ in }

    init(memory: MemoryStore) { self.memory = memory; reload() }

    var names: [String] { known.map(\.name) }

    func reload() {
        known = memory.people().map { person in
            (person.name, person.print.withUnsafeBytes { raw in (0..<raw.count / 4).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) } })
        }
        if let current, !names.contains(current) { self.current = nil }
    }

    func meet(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        samples = []
        meeting = clean
    }

    /// Meeting someone, or not sure who's there.
    func wantsLook(_ now: Double = uptime()) -> Bool { meeting != nil || (now - currentAt > 15 && !known.isEmpty) }
    /// Someone just arrived: look again straight away.
    func refresh() { current = nil; currentAt = -1000 }

    func look(_ print: [Float]) {
        if let name = meeting {
            samples.append(print)
            guard samples.count >= 5 else { return }
            let average = Self.average(samples)
            memory.meet(name, print: average.withUnsafeBytes { Data($0) })
            meeting = nil
            samples = []
            reload()
            current = name
            currentAt = uptime()
            onMet(name)
            return
        }
        current = Self.who(print, known)
        currentAt = uptime()
    }

    func forget(_ person: KnownPerson) { memory.forget(person); reload() }

    /// The closest face, if it's close enough and clearly closer than the rest.
    static func who(_ print: [Float], _ known: [(name: String, print: [Float])]) -> String? {
        let scored = known.map { ($0.name, similarity(print, $0.print)) }.sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 > close, best.1 - (scored[safe: 1]?.1 ?? 0) > clearly else { return nil }
        return best.0
    }

    static func average(_ list: [[Float]]) -> [Float] {
        guard let first = list.first else { return [] }
        return first.indices.map { i in list.reduce(0) { $0 + $1[i] } / Float(list.count) }
    }

    static func similarity(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return na == 0 || nb == 0 ? 0 : Double(dot / (na.squareRoot() * nb.squareRoot()))
    }
}
