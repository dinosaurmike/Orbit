@preconcurrency import AVFoundation
import Foundation
import Speech

/// Apple's speech recognition, on this iPhone only (never Apple's servers). Used to hear a wake phrase of
/// your own, and to understand you when Orbit talks through NOVA.
final class SpeechEar {
    /// The words so far in this stretch of speech; `done` when iOS has settled on them.
    var onWords: (_ words: String, _ done: Bool) -> Void = { _, _ in }
    var onProblem: (String) -> Void = { _ in }
    private(set) var running = false

    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private nonisolated let request = Shared<Request?>(nil)
    private var turn = 0
    private var failures = 0

    /// The request may be fed from any thread (Apple's documentation), so passing it across is fine.
    private nonisolated struct Request: @unchecked Sendable { var it: SFSpeechAudioBufferRecognitionRequest }
    private nonisolated static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    static var allowed: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized }
    static func askPermission() async -> Bool {
        await withCheckedContinuation { reply in ask { reply.resume(returning: $0) } }
    }
    private nonisolated static func ask(_ done: @escaping @Sendable (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { done($0 == .authorized) }
    }

    /// Why it can't be used for this language, or nil.
    static func problem(_ language: String) -> String? {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .denied, .restricted: return tr("Speech recognition isn't allowed. Turn it on in iOS Settings › Orbit", "Die Spracherkennung ist nicht erlaubt. Schalte sie in iOS unter Einstellungen › Orbit ein")
        case .notDetermined: return tr("Speech recognition hasn't been allowed yet", "Die Spracherkennung ist noch nicht erlaubt")
        default: break
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else { return tr("This iPhone can't recognise that language", "Dieses iPhone erkennt diese Sprache nicht") }
        return recognizer.supportsOnDeviceRecognition ? nil : tr("Speech recognition for this language isn't on the iPhone yet. Add it under Settings › General › Keyboard › Dictation", "Die Spracherkennung für diese Sprache ist noch nicht auf dem iPhone. Füge sie unter Einstellungen › Allgemein › Tastatur › Diktierfunktion hinzu")
    }

    static func locale(_ settings: Settings) -> String { settings.german ? "de-DE" : "en-US" }

    func start(_ language: String, hints: [String] = []) {
        stop()
        if let problem = Self.problem(language) { onProblem(problem); return }
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
        running = true
        failures = 0
        self.hints = hints
        listen()
    }

    private var hints: [String] = []

    func stop() {
        running = false
        turn += 1
        request.value?.it.endAudio()
        request.value = nil
        task?.cancel()
        task = nil
    }

    /// Forgets what's been said so far and listens afresh (after an answer, or once the words are used).
    func restart() { if running { listen() } }

    private func listen() {
        turn += 1
        request.value?.it.endAudio()
        task?.cancel()
        guard let recognizer else { return }
        let new = SFSpeechAudioBufferRecognitionRequest()
        new.requiresOnDeviceRecognition = true
        new.shouldReportPartialResults = true
        new.contextualStrings = hints
        new.taskHint = .dictation
        request.value = Request(it: new)
        let mine = turn
        task = Self.begin(recognizer, new) { [weak self] words, done, error in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.heard(words, done, error, mine) } }
        }
    }

    /// Outside the main actor: iOS calls back on a thread of its own.
    private nonisolated static func begin(_ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest,
                                          _ tell: @escaping @Sendable (String?, Bool, String?) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            tell(result?.bestTranscription.formattedString, result?.isFinal ?? false, error?.localizedDescription)
        }
    }

    private func heard(_ words: String?, _ done: Bool, _ error: String?, _ from: Int) {
        guard running, from == turn else { return }
        if let words, !words.isEmpty { failures = 0; onWords(words, done) }
        guard done || error != nil, from == turn else { return }
        failures += 1
        guard failures < 20 else { stop(); onProblem(error ?? tr("Speech recognition stopped", "Die Spracherkennung hat angehalten")); return }
        // "No speech" ends a request after a while: quietly begin another
        Task {
            try? await Task.sleep(for: .milliseconds(min(100 * failures, 2000)))
            if running && from == turn { listen() }
        }
    }

    nonisolated func hear(_ samples: [Int16]) {
        guard let request = request.value, let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(samples.count)),
              let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for i in samples.indices { out[i] = Float(samples[i]) / 32768 }
        request.it.append(buffer)
    }

    /// Is one of these phrases the last thing said? Whole words only, so "orbital" isn't its name.
    nonisolated static func hears(_ phrases: String, in words: String) -> Bool {
        func plain(_ s: some StringProtocol) -> [String] {
            s.lowercased().folding(options: .diacriticInsensitive, locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let said = Array(plain(words).suffix(8))
        return phrases.split(separator: ",").map(plain).contains { phrase in
            guard !phrase.isEmpty, said.count >= phrase.count else { return false }
            return (0...said.count - phrase.count).contains { Array(said[$0..<$0 + phrase.count]) == phrase }
        }
    }
}
