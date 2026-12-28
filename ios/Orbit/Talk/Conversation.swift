import Foundation
import Observation

/// One conversation at a time, with whichever brain is chosen: when it opens and closes, whose turn it is,
/// what the eyes should show, and what gets written down. The brain only listens and answers.
@Observable final class Conversation {
    static let glide = 0.5            // after its name, the eyes ease from idle into listening over this long

    var status = ""
    private(set) var caption = ""
    @ObservationIgnored private(set) var captionAt = -1000.0
    @ObservationIgnored private(set) var offlineAt = -1000.0
    private(set) var open = false      // drives settings pages; the eyes ask `active`

    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let audio: AudioHub
    @ObservationIgnored private let memory: MemoryStore
    @ObservationIgnored private var brain: (any Brain)?

    /// Set by Companion.
    @ObservationIgnored var makeBrain: () -> any Brain = { fatalError("no brain") }
    @ObservationIgnored var makeBrief: (_ wokenByName: Bool) -> Brief = { _ in Brief() }
    @ObservationIgnored var onTools: ([ToolCall], any Brain) -> Void = { _, _ in }
    /// One text question, for the diary.
    @ObservationIgnored var ask: (String) async throws -> String = { _ in "" }
    @ObservationIgnored var onChange: () -> Void = {}

    @ObservationIgnored private var ready = false
    @ObservationIgnored private var readyAt = 0.0
    @ObservationIgnored private var connectingSince = 0.0
    @ObservationIgnored private var lastHeard = -100.0       // your voice was loud enough
    @ObservationIgnored private var lastActivity = 0.0       // either of you said something
    @ObservationIgnored private var waitingForReply = false
    @ObservationIgnored private var replyFinished = true
    @ObservationIgnored private var greeting: String?
    @ObservationIgnored private var early: [[Int16]] = []    // your voice from while it was still connecting
    @ObservationIgnored private var skipChunks = 0           // the end of its own name
    @ObservationIgnored private var wokenByName = false
    @ObservationIgnored private var muteUntil = 0.0          // its own quick "Yes?"
    /// Connected early because you started talking to it; nothing is sent unless its name comes.
    @ObservationIgnored private var warm = false
    @ObservationIgnored private var lastWarmAt = -100.0
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var retrying: Task<Void, Never>?
    @ObservationIgnored private var transcript = ""
    @ObservationIgnored private var speaker = ""

    init(settings: Settings, audio: AudioHub, memory: MemoryStore) {
        self.settings = settings
        self.audio = audio
        self.memory = memory
    }

    var active: Bool { (brain != nil && !warm) || retrying != nil }
    var connecting: Bool { brain != nil && !ready && !warm }
    var connectingFor: Double { connecting ? uptime() - connectingSince : 0 }
    var speaking: Bool { audio.isSpeaking }

    // MARK: Opening

    /// Opens a conversation. With `greet`, Orbit speaks first.
    func start(greet: String? = nil, fromWakeWord: Bool = false, fastEar: Bool = true) {
        if brain != nil {
            if warm && fromWakeWord && greet == nil { claimWarm(fastEar) } else if warm { dropWarm(); start(greet: greet) }
            return
        }
        guard retrying == nil else { return }
        wokenByName = fromWakeWord && greet == nil
        greeting = greet
        skipChunks = fromWakeWord ? (fastEar ? 2 : 4) : 0
        retries = 0
        let reason = fromWakeWord ? "You said its name" : greet == nil ? "You tapped it"
            : "It started by itself: " + greet!.trimmingCharacters(in: CharacterSet(charactersIn: "( ")).prefix(120)
        connect(reason: reason)
    }

    private func connect(reason: String?) {
        let brain = makeBrain()
        if let problem = brain.problem {
            status = problem
            greeting = nil
            return
        }
        if let reason { memory.beginTalk(reason, on: settings.convoLogOn) } else { memory.note(.note, "Reconnected") }
        attach(brain)
        status = tr("Connecting…", "Verbinde …")
        open = true
        audio.duckOthers(true)
        onChange()
        brain.open(makeBrief(wokenByName))
    }

    private func attach(_ brain: any Brain) {
        self.brain = brain
        ready = false
        connectingSince = uptime()
        lastActivity = uptime()
        replyFinished = true
        waitingForReply = false
        brain.onEvent = { [weak self, weak brain] event in
            guard let self, let brain, self.brain === brain else { return }   // from an old conversation
            handle(event, brain)
        }
    }

    /// Opens the connection a moment early. At most once every 20 seconds; closes after 4 unless its name comes.
    func prewarm() {
        guard settings.connectEarly, brain == nil, retrying == nil, uptime() - lastWarmAt > 20 else { return }
        let brain = makeBrain()
        guard brain is GeminiLive, brain.problem == nil else { return }
        lastWarmAt = uptime()
        warm = true
        wokenByName = true
        attach(brain)
        brain.open(makeBrief(true))
        Task { [weak self, weak brain] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, let brain, warm, self.brain === brain else { return }
            dropWarm()
        }
    }

    private func claimWarm(_ fastEar: Bool) {
        warm = false
        memory.beginTalk("You said its name (already connected)", on: settings.convoLogOn)
        skipChunks = fastEar ? 2 : 4
        status = ready ? tr("Listening…", "Ich höre zu …") : tr("Connecting…", "Verbinde …")
        open = true
        audio.duckOthers(true)
        lastActivity = uptime()
        if ready { readyAt = uptime() }
        onChange()
    }

    private func dropWarm() {
        guard warm else { return }
        warm = false
        wokenByName = false
        ready = false
        let old = brain
        brain = nil
        old?.close()
    }

    // MARK: Closing

    func stop(_ why: String = "") {
        if warm { dropWarm(); return }
        guard active else { return }
        finish(why)
    }

    private func finish(_ why: String) {
        let old = brain
        brain = nil
        old?.close()
        retrying?.cancel()
        retrying = nil
        ready = false
        open = false
        greeting = nil
        wokenByName = false
        muteUntil = 0
        early = []
        audio.hushVoice()
        audio.duckOthers(false)
        memory.endTalk(why.isEmpty ? "You ended it" : why)
        status = why
        writeDiary()
        onChange()
    }

    // MARK: During

    /// Tells it something mid-conversation (a reminder that's due). False if none is open.
    @discardableResult func tell(_ text: String) -> Bool {
        guard let brain, !warm else { return false }
        memory.note(.note, "Orbit was told: " + text.prefix(200))
        lastActivity = uptime()
        if ready { brain.tell(text) } else { greeting = text }
        return true
    }

    func hush() { audio.hushVoice(); if !warm { brain?.hush() } }
    func keepAlive() { lastActivity = uptime() }

    /// Its own quick "Yes?" straight away; the microphone's copy of it isn't passed on.
    func sayNow(_ pcm: Data) {
        muteUntil = uptime() + Double(pcm.count / 2) / 24_000 + 0.15
        audio.say(pcm)
    }

    /// Each 50 ms of your voice.
    func hear(_ samples: [Int16]) {
        guard let brain, !warm, uptime() >= muteUntil else { return }
        if skipChunks > 0 { skipChunks -= 1; return }
        guard ready else {
            early.append(samples)
            if early.count > 100 { early.removeFirst() }
            return
        }
        let now = uptime()
        if audio.isSpeaking || brain.working {
            lastActivity = now
            // Without interrupting, don't pass on sound while it talks (so it can't hear itself)
            if audio.isSpeaking && !settings.allowInterrupt { return }
        } else if MicFeed.level(samples) > settings.voiceThreshold {
            lastHeard = now
        }
        brain.hear(samples)
    }

    /// Called about once a second: ends a conversation nobody is in any more.
    func tick() {
        guard ready, !warm, brain != nil else { return }
        if audio.isSpeaking || brain?.working == true { lastActivity = uptime(); return }
        if uptime() - lastActivity > settings.quietTimeout { finish("Ended after a quiet spell") }
    }

    private func handle(_ event: BrainEvent, _ brain: any Brain) {
        switch event {
        case .ready:
            ready = true
            readyAt = uptime()
            if warm { return }
            retries = 0
            lastActivity = uptime()
            status = tr("Listening…", "Ich höre zu …")
            if let greeting { brain.tell(greeting); self.greeting = nil }
            early.forEach(brain.hear)
            early = []
            onChange()
        case .audio(let pcm):
            waitingForReply = false
            lastActivity = uptime()
            audio.say(pcm)
        case .interrupted:
            audio.hushVoice()
            replyFinished = true
        case .heard(let words):
            write("Them", words)
            memory.note(.heard, words)
            if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lastActivity = uptime()
                if !audio.isSpeaking { waitingForReply = true }
            }
        case .said(let words):
            write("Orbit", words)
            memory.note(.said, words)
            if replyFinished { caption = "" }
            replyFinished = false
            caption = String((caption + words).suffix(160))
            captionAt = uptime()
        case .turnDone: replyFinished = true
        case .status(let text): status = text
        case .tools(let calls):
            lastActivity = uptime()
            for call in calls { memory.note(.tool, call.name + " " + JSON.text(call.args)) }
            onTools(calls, brain)
        case .closed(let why, let retry, let offline):
            if warm { warm = false; wokenByName = false; self.brain = nil; ready = false; return }
            if offline { offlineAt = uptime() }
            guard retry, retries < 2 else { finish(why); return }
            retries += 1
            self.brain = nil
            ready = false
            audio.hushVoice()
            status = tr("Lost the connection for a moment. Trying again…", "Kurz die Verbindung verloren. Neuer Versuch …")
            let wait = retries == 1 ? 1.5 : 4.0
            retrying = Task {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                retrying = nil
                connect(reason: nil)
            }
        }
    }

    // MARK: For the eyes

    func mood() -> Mood {
        if warm { return .idle }
        // After a tap: attentive at once. After its name: calm until connected, then one smooth glide.
        guard ready else { return brain != nil && !wokenByName ? .listening : .idle }
        if audio.isSpeaking { waitingForReply = false; return .speaking }
        if brain?.working == true { return .thinking }
        let quiet = uptime() - lastHeard
        if quiet < 0.4 { return .hearing }
        if waitingForReply {
            if quiet < 6 { return .thinking }
            waitingForReply = false   // no reply came; probably just a noise
        }
        return .listening
    }

    var listeningGlide: Double {
        guard wokenByName, ready else { return 1 }
        let t = ((uptime() - readyAt) / Self.glide).clamped(to: 0...1)
        return t * t * (3 - 2 * t)
    }

    // MARK: The diary

    private func write(_ who: String, _ words: String) {
        guard settings.memoryOn, settings.diaryOn, !words.isEmpty else { return }
        if who != speaker { transcript += "\n\(who): "; speaker = who }
        transcript += words
        if transcript.count > 20_000 { transcript = String(transcript.suffix(20_000)) }
    }

    /// One line about the conversation, unless it was only a quick command or small talk.
    private func writeDiary() {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        transcript = ""
        speaker = ""
        let theirs = text.split(separator: "\n").filter { $0.hasPrefix("Them:") }.reduce(0) { $0 + $1.count - 5 }
        guard settings.memoryOn, settings.diaryOn, theirs >= 40 else { return }
        let prompt = Prompts.diary(settings, text)
        Task {
            do {
                if let line = Self.diaryLine(try await ask(prompt)) { memory.add(.diary, line) }
            } catch {
                log.notice("No diary line: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func diaryLine(_ reply: String) -> String? {
        let line = reply.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\t")) }.first { !$0.isEmpty }
        guard let line, !line.uppercased().hasPrefix("SKIP") else { return nil }
        return String(line.prefix(300))
    }
}
