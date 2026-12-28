import AVFoundation
import Foundation

/// The microphone's sound, cut into 50 ms pieces of 16 kHz mono, handed to whoever listens (the wake
/// word, the beat finder, a conversation). Nothing is stored. Listeners run on the microphone's own
/// queue, never on the main thread, so a busy screen can't make the voice stutter.
nonisolated final class MicFeed: @unchecked Sendable {
    typealias Listener = @Sendable ([Int16]) -> Void
    static let chunk = 800

    private let queue = DispatchQueue(label: "orbit.mic", qos: .userInteractive)
    private let listeners = Shared<[String: Listener]>([:])
    private let loudness = Shared(0.0)
    private var rest: [Int16] = []

    /// How loud it is now, 0..1.
    var level: Double { loudness.value }

    func listen(_ id: String, _ listener: Listener?) { listeners.change { $0[id] = listener } }

    func feed(_ samples: [Int16]) {
        queue.async { [self] in
            rest += samples
            while rest.count >= Self.chunk {
                let piece = Array(rest.prefix(Self.chunk))
                rest.removeFirst(Self.chunk)
                loudness.value = Self.level(piece)
                for listener in listeners.value.values { listener(piece) }
            }
        }
    }

    func silence() {
        queue.async { [self] in rest = []; loudness.value = 0 }
    }

    static func level(_ samples: [Int16]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return ((sum / Double(samples.count)).squareRoot() / 3000).clamped(to: 0...1)
    }
}

/// Converts whatever the microphone delivers (usually 48 kHz float) to 16 kHz, 16-bit mono.
private nonisolated final class MicConverter: @unchecked Sendable {   // used by one tap at a time
    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private let feed: MicFeed

    init?(from format: AVAudioFormat, feed: MicFeed) {
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: mono, to: target) else { return nil }
        self.converter = converter
        self.target = target
        self.feed = feed
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let input = firstChannel(of: buffer) else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let source = input
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : source
        }
        guard out.frameLength > 0, let data = out.int16ChannelData else { return }
        feed.feed(Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength))))
    }

    /// With echo cancelling on, iOS may hand over several channels; the first is the clean voice.
    private func firstChannel(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format.channelCount > 1 || buffer.format.isInterleaved else { return buffer }
        guard let from = buffer.floatChannelData, let copy = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: buffer.frameLength),
              let to = copy.floatChannelData else { return nil }
        copy.frameLength = buffer.frameLength
        let step = buffer.stride
        for i in 0..<Int(buffer.frameLength) { to[0][i] = from[0][i * step] }
        return copy
    }
}

/// Makes the soundscape's sound on the audio thread. The volume eases, so nothing starts or stops with a click.
private nonisolated final class ScapeSource: @unchecked Sendable {
    let target = Shared(Float(0))
    private let scape: Soundscape
    private var shown: Float = 0
    init(_ name: String, rate: Double) { scape = Soundscape(name, rate: rate) }

    func render(_ frames: Int, _ list: UnsafeMutableAudioBufferListPointer) {
        let goal = target.value
        for i in 0..<frames {
            shown += (goal - shown) * (goal > shown ? 0.00004 : 0.00012)
            let s = scape.next()
            for (channel, buffer) in list.enumerated() {
                buffer.mData?.assumingMemoryBound(to: Float.self)[i] = Float(tanh(channel == 0 ? s.0 : s.1)) * 0.8 * shown
            }
        }
    }
}

/// All of Orbit's sound in one engine: microphone in, voice, little sounds and soundscapes out. One
/// engine matters: iOS's echo canceller then knows exactly what Orbit is saying, so you can talk over
/// it and it still hears its name through its own music.
final class AudioHub {
    let mic = MicFeed()
    private(set) var running = false
    private(set) var micRunning = false
    /// The last thing that went wrong, in words (shown on the Status page).
    private(set) var problem = ""

    private let settings: Settings
    private var engine = AVAudioEngine()
    private var voice = AVAudioPlayerNode()
    private var effects: [AVAudioPlayerNode] = []
    private var nextEffect = 0
    private var scape: (source: ScapeSource, node: AVAudioSourceNode, name: String)?
    private let voiceFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private let soundFormat = AVAudioFormat(standardFormatWithSampleRate: SoundMaker.rate, channels: 1)!
    private var clips: [Sound: AVAudioPCMBuffer] = [:]
    private var wantMic = false
    private var ducking = false
    private var watching: [Task<Void, Never>] = []

    // The voice: which frames have been queued, and how loud each 50 ms of them is
    private var queuedTo: Double = 0
    private var levels: [(end: Double, level: Double)] = []
    private var quietAfter = -100.0

    /// After a "shh": only reminders and timers make a sound until then (`uptime()`).
    var hushedUntil = -1.0
    /// When it last answered its name out loud: the listening chime then stays quiet.
    var repliedAt = -100.0
    private(set) var lastPlayedAt = -100.0

    init(settings: Settings) {
        self.settings = settings
        Task { await makeClips() }
        let center = NotificationCenter.default
        watching = [
            Task { [weak self] in
                for await _ in center.notifications(named: .AVAudioEngineConfigurationChange).map({ _ in () }) { self?.restart() }
            },
            Task { [weak self] in
                for await _ in center.notifications(named: AVAudioSession.mediaServicesWereResetNotification).map({ _ in () }) { self?.restart() }
            },
            Task { [weak self] in   // a phone call or Siri took the sound: come back when it's over
                for await ended in center.notifications(named: AVAudioSession.interruptionNotification).map({
                    ($0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
                }) {
                    if ended { self?.restart() } else { self?.running = false; self?.micRunning = false; self?.mic.silence() }
                }
            }
        ]
    }

    deinit { watching.forEach { $0.cancel() } }

    // MARK: Starting and stopping

    /// Turns the microphone on or off. Off means off: the engine is rebuilt without an input, so iOS's
    /// orange dot goes out too.
    func setMic(_ on: Bool) {
        guard on != wantMic || !running else { return }
        wantMic = on
        rebuild()
    }

    func stopAll() {
        wantMic = false
        teardown()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private var restarting: Task<Void, Never>?
    private func restart() {
        // Route changes come in bursts (headphones, car, speaker); settle first
        restarting?.cancel()
        restarting = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            rebuild()
        }
    }

    private func teardown() {
        if engine.isRunning || running { engine.stop() }
        if micRunning { engine.inputNode.removeTap(onBus: 0) }
        running = false
        micRunning = false
        mic.silence()
        queuedTo = 0
        levels = []
    }

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.mixWithOthers]
        if ducking && settings.musicDuck { options.insert(.duckOthers) }
        if wantMic {
            options.formUnion([.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
            try session.setCategory(.playAndRecord, mode: .default, options: options)
        } else {
            try session.setCategory(.playback, mode: .default, options: options)
        }
        try session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)
    }

    private func rebuild() {
        let playing = scape
        teardown()
        engine = AVAudioEngine()
        voice = AVAudioPlayerNode()
        effects = (0..<3).map { _ in AVAudioPlayerNode() }
        problem = ""
        do {
            try configureSession()
            if wantMic { try addMicrophone() }
            engine.attach(voice)
            engine.connect(voice, to: engine.mainMixerNode, format: voiceFormat)
            for node in effects {
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: soundFormat)
            }
            if let playing { attach(playing) }
            engine.prepare()
            try engine.start()
            running = true
            micRunning = wantMic
            voice.play()
            effects.forEach { $0.play() }
        } catch {
            problem = "Sound couldn't start: \(error.localizedDescription)"
            log.error("Audio engine: \(error.localizedDescription, privacy: .public)")
            if wantMic && micRunning == false { micRunning = false }
        }
    }

    private func addMicrophone() throws {
        let input = engine.inputNode
        #if !targetEnvironment(simulator)
        // Echo cancelling, so it can listen while it talks. The Simulator has none.
        if settings.allowInterrupt {
            try input.setVoiceProcessingEnabled(true)
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        #endif
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let converter = MicConverter(from: format, feed: mic) else {
            throw OrbitError(tr("no microphone found", "kein Mikrofon gefunden"))
        }
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate * 0.05), format: format, block: Self.tap(converter))
        micRunning = true
    }

    /// Made outside the main actor on purpose: the tap runs on the audio thread.
    private nonisolated static func tap(_ converter: MicConverter) -> AVAudioNodeTapBlock {
        { buffer, _ in converter.take(buffer) }
    }

    /// Lowers other apps' music during a conversation, and lets it come back afterwards.
    func duckOthers(_ on: Bool) {
        guard on != ducking else { return }
        ducking = on
        guard running else { return }
        try? configureSession()
        if !on {   // iOS only lifts the ducking when the session is reactivated
            try? AVAudioSession.sharedInstance().setActive(true, options: [])
        }
    }

    // MARK: Its voice (24 kHz, 16-bit, as it streams in)

    private var playhead: Double? {
        guard running, let node = voice.lastRenderTime, node.isSampleTimeValid, let time = voice.playerTime(forNodeTime: node) else { return nil }
        return Double(time.sampleTime)
    }

    func say(_ pcm: Data) {
        let count = pcm.count / 2
        guard running, count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: voiceFormat, frameCapacity: AVAudioFrameCount(count)),
              let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        let volume = Float(settings.voiceVolume)
        pcm.withUnsafeBytes { raw in
            for i in 0..<count { out[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768 * volume }
        }
        var at = max(queuedTo, playhead ?? 0)
        for start in stride(from: 0, to: count, by: 1200) {
            let end = min(start + 1200, count)
            var sum: Float = 0
            for i in start..<end { sum += out[i] * out[i] }
            at += Double(end - start)
            levels.append((at, (Double((sum / Float(end - start)).squareRoot()) * 32768 / 4000).clamped(to: 0...1)))
        }
        queuedTo = at
        voice.scheduleBuffer(buffer, completionHandler: nil)
        if !voice.isPlaying { voice.play() }
    }

    /// Stop talking at once (you interrupted).
    func hushVoice() {
        voice.stop()
        queuedTo = 0
        levels = []
        if running { voice.play() }
    }

    /// Seconds of speech still to come.
    var speechLeft: Double { max(queuedTo - (playhead ?? queuedTo), 0) / 24_000 }

    /// Talking now, or only just stopped (0.4 s, so a breath between words doesn't look like the end).
    var isSpeaking: Bool {
        if speechLeft > 0 { quietAfter = uptime(); return true }
        return uptime() - quietAfter < 0.4
    }

    var voiceLevel: Double {
        guard let now = playhead else { return 0 }
        if let done = levels.firstIndex(where: { $0.end > now }) { levels.removeFirst(done) } else { levels.removeAll() }
        return levels.first?.level ?? 0
    }

    // MARK: Little sounds

    private func makeClips() async {
        let made = await Self.synthesize()
        for (sound, samples) in made {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: soundFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { continue }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            clips[sound] = buffer
        }
        if let first = waitingSound { waitingSound = nil; play(first) }
    }

    @concurrent private static func synthesize() async -> [Sound: [Float]] {
        Dictionary(uniqueKeysWithValues: Sound.allCases.map { ($0, SoundMaker.make($0)) })
    }

    private var waitingSound: Sound?

    /// volume: 0..1 on top of the volume chosen in settings.
    func play(_ sound: Sound, _ volume: Double = 1) {
        guard settings.soundsOn else { return }
        if uptime() < hushedUntil && sound != .chime && sound != .timer { return }
        guard let clip = clips[sound] else { waitingSound = sound; return }
        if !running { rebuild() }
        guard running else { return }
        let node = effects[nextEffect]
        nextEffect = (nextEffect + 1) % effects.count
        lastPlayedAt = uptime() + Double(clip.frameLength) / SoundMaker.rate
        node.volume = Float((settings.soundVolume * volume).clamped(to: 0...1))
        node.scheduleBuffer(clip, at: nil, options: .interrupts, completionHandler: nil)
        node.play()
    }

    // MARK: Soundscapes

    private func attach(_ s: (source: ScapeSource, node: AVAudioSourceNode, name: String)) {
        let made = Self.makeNode(s.source)
        scape = (s.source, made, s.name)
        engine.attach(made)
        engine.connect(made, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: 32_000, channels: 2))
    }

    private nonisolated static func makeNode(_ source: ScapeSource) -> AVAudioSourceNode {
        AVAudioSourceNode(format: AVAudioFormat(standardFormatWithSampleRate: 32_000, channels: 2)!) { _, _, frames, list in
            source.render(Int(frames), UnsafeMutableAudioBufferListPointer(list))
            return noErr
        }
    }

    func startScape(_ name: String) {
        endScape()
        if !running { rebuild() }
        guard running else { return }
        let source = ScapeSource(name, rate: 32_000)
        attach((source, Self.makeNode(source), name))
        source.target.value = 1
    }

    func setScape(level: Double) { scape?.source.target.value = Float(level) }

    func endScape() {
        guard let old = scape else { return }
        scape = nil
        old.source.target.value = 0
        let engine = engine
        Task {   // let it fade first
            try? await Task.sleep(for: .seconds(1))
            engine.disconnectNodeOutput(old.node)
            engine.detach(old.node)
        }
    }
}
