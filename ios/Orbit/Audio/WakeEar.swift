import CoreML
import Foundation

/// Hears "Orbit" and "Orby", on this iPhone only. Three small networks in a row (the same ones as the
/// Android app, turned into Core ML): sound → picture of the sound → what it sounds like → its name or not.
nonisolated final class WakeEar: @unchecked Sendable {   // `listen` runs on the microphone's queue only
    static let maybe = 0.15

    private let mel: MLModel, embedding: MLModel, name: MLModel
    let threshold = Shared(0.5)
    /// The latest score, for the settings page's meter.
    let score = Shared(0.0)
    private let onMaybe: @Sendable () -> Void
    private let onHeard: @Sendable () -> Void

    private var samples: [Float] = []          // the last 480, then new ones
    private var frames: [Float] = []           // 32 numbers per 10 ms
    private var sounds: [[Float]] = []         // 96 numbers per 80 ms
    private var inARow = 0
    private var quietUntil = 0.0, lastAt = 0.0, saidMaybe = 0.0

    init(onMaybe: @escaping @Sendable () -> Void, onHeard: @escaping @Sendable () -> Void) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly   // tiny networks: the CPU is quickest and coolest
        func load(_ file: String) throws -> MLModel {
            guard let url = Bundle.main.url(forResource: file, withExtension: "mlmodelc") else { throw OrbitError("\(file) is missing") }
            return try MLModel(contentsOf: url, configuration: configuration)
        }
        mel = try load("WakeMel")
        embedding = try load("WakeEmbedding")
        name = try load("WakeOrbit")
        self.onMaybe = onMaybe
        self.onHeard = onHeard
        reset()
    }

    private func reset() {
        samples = [Float](repeating: 0, count: 480)
        frames = [Float](repeating: 1, count: 76 * 32)
        sounds = []
        inARow = 0
    }

    private static func run(_ model: MLModel, _ values: [Float], _ shape: [Int]) -> [Float]? {
        guard let input = try? MLMultiArray(shape: shape.map(NSNumber.init), dataType: .float32) else { return nil }
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in _ = buffer.update(from: values) }
        guard let features = try? MLDictionaryFeatureProvider(dictionary: ["x": input]), let out = try? model.prediction(from: features),
              let first = out.featureNames.first, let array = out.featureValue(for: first)?.multiArrayValue else { return nil }
        return MLShapedArray<Float>(converting: array).scalars
    }

    /// The score for these samples if a full 80 ms came together (for tests), else nil.
    @discardableResult func listen(_ new: [Int16], now: Double = uptime()) -> Double? {
        if now - lastAt > 0.5 { reset() }       // after a gap (it was asleep), old sound means nothing
        lastAt = now
        samples += new.map(Float.init)
        var latest: Double?
        while samples.count >= 1760 {
            let window = Array(samples.prefix(1760))
            samples.removeFirst(1280)
            guard let picture = Self.run(mel, window, [1, 1760]) else { return nil }
            frames += picture.map { $0 / 10 + 2 }
            frames.removeFirst(max(0, frames.count - 76 * 32))
            guard let sound = Self.run(embedding, frames, [1, 76, 32, 1]) else { return nil }
            sounds.append(sound)
            if sounds.count > 16 { sounds.removeFirst() }
            guard sounds.count == 16, let result = Self.run(name, sounds.flatMap { $0 }, [1, 16, 96])?.first else { continue }
            latest = Double(result)
            score.value = Double(result)
            judge(Double(result), now)
        }
        return latest
    }

    private func judge(_ score: Double, _ now: Double) {
        guard now >= quietUntil else { inARow = 0; return }
        if score >= Self.maybe && now - saidMaybe > 1 { saidMaybe = now; onMaybe() }
        inARow = score >= threshold.value ? inARow + 1 : 0
        if inARow >= 2 { inARow = 0; quietUntil = now + 1.5; onHeard() }
    }
}
