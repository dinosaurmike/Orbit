import Foundation
import Observation

/// One setting, saved the moment it changes and observed by the screens that show it.
/// (The `@Observable` macro can't be combined with property wrappers, so `Settings` does its own
/// observing here; that keeps every option a single readable line.)
@propertyWrapper
struct Saved<Value> {
    let key: String
    private var value: Value

    init(wrappedValue: Value, _ key: String) {
        self.key = key
        value = wrappedValue
        if let stored = Settings.defaults.object(forKey: key) as? Value { value = stored }
    }

    @available(*, unavailable, message: "only for Settings")
    var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }

    static subscript(
        _enclosingInstance settings: Settings,
        wrapped wrapped: ReferenceWritableKeyPath<Settings, Value>,
        storage storage: ReferenceWritableKeyPath<Settings, Self>
    ) -> Value {
        get {
            settings.registrar.access(settings, keyPath: wrapped)
            return settings[keyPath: storage].value
        }
        set {
            settings.registrar.withMutation(of: settings, keyPath: wrapped) {
                settings[keyPath: storage].value = newValue
            }
            Settings.defaults.set(newValue, forKey: settings[keyPath: storage].key)
        }
    }
}

/// A secret (an API key or token): kept in the Keychain, never in UserDefaults or source code.
@propertyWrapper
struct Secret {
    let key: String
    private var value: String

    init(_ key: String) {
        self.key = key
        value = Keychain.read(key) ?? ""
    }

    @available(*, unavailable, message: "only for Settings")
    var wrappedValue: String {
        get { fatalError() }
        set { fatalError() }
    }

    static subscript(
        _enclosingInstance settings: Settings,
        wrapped wrapped: ReferenceWritableKeyPath<Settings, String>,
        storage storage: ReferenceWritableKeyPath<Settings, Self>
    ) -> String {
        get {
            settings.registrar.access(settings, keyPath: wrapped)
            return settings[keyPath: storage].value
        }
        set {
            let clean = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            settings.registrar.withMutation(of: settings, keyPath: wrapped) {
                settings[keyPath: storage].value = clean
            }
            Keychain.write(clean, for: settings[keyPath: storage].key)
        }
    }
}

/// Everything the user can change. The keys match the Android app's, so the two stay comparable.
/// What Orbit *remembers* (notes, diary, faces, reminders…) lives in `MemoryStore`, not here.
final class Settings: Observable {
    /// Tests swap this for a throw-away suite.
    nonisolated(unsafe) static var defaults = inTests ? UserDefaults(suiteName: "orbit.tests")! : .standard
    fileprivate let registrar = ObservationRegistrar()

    // ---- Who it is and which mind it talks with ----
    @Saved("companionName") var companionName = "Orbit"
    @Saved("personality") var personality = Personality.friendly
    @Saved("language") var language = Settings.startLanguage   // "de", "en" or "auto"
    @Saved("provider") var provider = ProviderKind.gemini.rawValue
    @Secret("apiKey") var geminiKey
    @Saved("voice") var voice = "Puck"
    @Saved("geminiModel") var geminiModel = "gemini-3.8-live"

    // Text AIs: the iPhone listens and speaks for them (see docs/PROVIDERS.md)
    @Secret("claudeKey") var claudeKey
    @Saved("claudeModel") var claudeModel = ClaudeAI.usual
    @Secret("chatGPTAccount") var chatGPTAccount        // the whole sign-in, as JSON
    @Saved("chatGPTModel") var chatGPTModel = ""         // empty: the first one the account offers
    @Saved("agentHostId") var agentHostId = ""           // names this iPhone to OpenAI; not a secret
    @Secret("nvidiaKey") var nvidiaKey
    @Saved("nvidiaModel") var nvidiaModel = NvidiaAI.usual
    @Saved("ollamaAddress") var ollamaAddress = ""
    @Secret("ollamaKey") var ollamaKey                   // only for Ollama's cloud
    @Saved("ollamaModel") var ollamaModel = ""

    // NOVA: the user's own agent server (see docs/NOVA.md)
    @Saved("novaAddress") var novaAddress = ""
    @Secret("novaToken") var novaToken
    @Secret("novaAccessId") var novaAccessId           // Cloudflare Access service token, optional
    @Secret("novaAccessSecret") var novaAccessSecret
    // The voice of every text AI. ElevenLabs once there's a key for it, the iPhone's own until then
    @Saved("novaVoice") var novaVoice = NovaVoiceKind.elevenLabs.rawValue
    @Saved("novaDeviceVoice") var novaDeviceVoice = ""   // AVSpeechSynthesisVoice identifier
    @Secret("elevenKey") var elevenKey
    @Saved("elevenVoice") var elevenVoice = ""
    @Saved("novaName") var novaName = "NOVA"
    @Saved("novaBriefing") var novaBriefing = false      // a spoken daily briefing on the first hello
    @Saved("lastNovaBriefing") var lastNovaBriefing = ""

    // ---- Talking ----
    @Saved("captions") var captions = false
    @Saved("showHints") var showHints = true
    @Saved("voiceThreshold") var voiceThreshold = 0.1
    @Saved("quietTimeout") var quietTimeout = 30.0
    @Saved("voiceVolume") var voiceVolume = 1.0          // its voice, on top of the iPhone's own volume
    @Saved("allowInterrupt") var allowInterrupt = true
    @Saved("webSearch") var webSearch = true
    @Saved("expressions") var expressions = true
    @Saved("naturalTalk") var naturalTalk = true
    @Saved("connectEarly") var connectEarly = true
    @Saved("greet") var greet = true
    @Saved("greetAfter") var greetAfter = 10.0
    @Saved("convoLogOn") var convoLogOn = true

    // ---- Its name ----
    @Saved("wakeWordOn") var wakeWordOn = false
    @Saved("wakePhrase") var wakePhrase = "orbit, orby"
    @Saved("fastWake") var fastWake = true
    @Saved("earThreshold") var earThreshold = 0.5
    @Saved("wakeReply") var wakeReply = true

    // ---- Seeing ----
    @Saved("cameraOn") var cameraOn = true
    @Saved("vision") var vision = true
    @Saved("noticeThings") var noticeThings = false
    @Saved("lastNoticed") var lastNoticed = ""
    @Saved("smileBack") var smileBack = true
    @Saved("gesturesOn") var gesturesOn = true
    @Saved("peopleOn") var peopleOn = false
    @Saved("petting") var petting = true
    @Saved("gainX") var gainX = 1.5
    @Saved("gainY") var gainY = 3.0
    @Saved("flipX") var flipX = false

    // ---- Rest, night and power ----
    @Saved("dozeAfter") var dozeAfter = 3.0
    @Saved("sleepAfterDoze") var sleepAfterDoze = 10.0
    @Saved("nightOn") var nightOn = false
    @Saved("nightStart") var nightStart = 22.0
    @Saved("nightEnd") var nightEnd = 7.0
    @Saved("nightSleep") var nightSleep = false
    @Saved("applianceOn") var applianceOn = true         // screen stays on while Orbit is open
    @Saved("smartBrightness") var smartBrightness = false
    @Saved("brightnessMax") var brightnessMax = 0.8

    // ---- Its own life ----
    @Saved("memoryOn") var memoryOn = true
    @Saved("userName") var userName = ""
    @Saved("innerLifeOn") var innerLifeOn = true
    @Saved("hobby") var hobby = ""
    @Saved("lastHomework") var lastHomework = ""
    @Saved("lastShared") var lastShared = ""
    @Saved("diaryOn") var diaryOn = true
    @Saved("birthday") var birthday = ""
    @Saved("lastBirthdayWish") var lastBirthdayWish = ""
    @Saved("hatched") var hatched = false
    @Saved("setupDone") var setupDone = false
    @Saved("firstMet") var firstMet = ""
    @Saved("lastMilestone") var lastMilestone = ""
    @Saved("lastLateNudge") var lastLateNudge = ""
    @Saved("focusUntil") var focusUntil = 0.0            // seconds since 1970; 0 = no focus session
    @Saved("nudges") var nudges = true
    @Saved("habits") var habits = true
    @Saved("liveliness") var liveliness = 0.6
    @Saved("soundsOn") var soundsOn = true
    @Saved("soundVolume") var soundVolume = 0.6

    // ---- Day: weather and calendar ----
    @Saved("weatherOn") var weatherOn = false
    @Saved("weatherTown") var weatherTown = ""
    @Saved("weatherSpot") var weatherSpot = ""           // "town|latitude|longitude"
    @Saved("lastWeather") var lastWeather = ""
    @Saved("tempUnit") var tempUnit = Locale.current.measurementSystem == .us ? "F" : "C"
    @Saved("weatherHello") var weatherHello = true
    @Saved("lastWeatherHello") var lastWeatherHello = ""
    @Saved("calendarOn") var calendarOn = false
    @Saved("lastCalendarMorning") var lastCalendarMorning = ""

    // ---- Music ----
    @Saved("musicOn") var musicOn = true
    @Saved("musicDuck") var musicDuck = true
    @Saved("musicGestures") var musicGestures = true
    @Saved("musicDance") var musicDance = true
    @Saved("musicColors") var musicColors = true
    @Saved("musicTitle") var musicTitle = true
    @Saved("musicMemory") var musicMemory = true
    @Saved("soundscapeVolume") var soundscapeVolume = 1.0   // radio and soundscapes, on top of the iPhone's volume

    // ---- The neck ----
    @Saved("neckOn") var neckOn = false
    @Saved("neckAddress") var neckAddress = ""
    @Saved("neckFollow") var neckFollow = 1.0
    @Saved("watchZone") var watchZone = 0.10
    @Saved("panRange") var panRange = 60.0
    @Saved("tiltUp") var tiltUp = 15.0
    @Saved("tiltDown") var tiltDown = 25.0
    @Saved("panCenter") var panCenter = 135.0
    @Saved("tiltCenter") var tiltCenter = 90.0
    @Saved("flipPan") var flipPan = false
    @Saved("flipTilt") var flipTilt = false
    @Saved("glados") var hanging = false                 // hanging upside down

    // ---- The computer: screen looks, Orbit Desk and coding agents ----
    @Saved("screenLookOn") var screenLookOn = true
    @Saved("screenSpotSet") var screenSpotSet = false
    @Saved("screenPan") var screenPan = 0.0
    @Saved("screenTilt") var screenTilt = 0.0
    @Saved("screenBackCamera") var screenBackCamera = true
    @Saved("screenSpotBack") var screenSpotBack = false
    @Saved("deskOn") var deskOn = false
    @Saved("deskAddress") var deskAddress = ""
    @Secret("deskSecret") var deskSecret
    @Saved("deskDeviceId") var deskDeviceId = ""
    @Saved("deskName") var deskName = ""
    @Saved("deskOnLeft") var deskOnLeft = false
    @Saved("deskScreen") var deskScreen = true
    @Saved("agentsOn") var agentsOn = true
    @Saved("agentSpeak") var agentSpeak = true
    @Saved("agentBoot") var agentBoot = ""
    @Saved("agentSince") var agentSince = 0
    @Saved("webhookOn") var webhookOn = false            // scripts can post news straight to the iPhone
    @Secret("webhookToken") var webhookToken

    // ---- Other Orbits on the same Wi-Fi ----
    @Saved("peersOn") var peersOn = false                // opt-in on iOS: it opens a port on the Wi-Fi
    @Saved("peerId") var peerId = ""

    // ---- How the eyes look ----
    @Saved("holographic") var holographic = true
    @Saved("eyeSize") var eyeSize = 1.0
    @Saved("ringThickness") var ringThickness = 1.0
    @Saved("fringes") var fringes = true
    @Saved("fringeSize") var fringeSize = 1.0
    @Saved("fringeSpeed") var fringeSpeed = 1.0
    @Saved("trail") var trail = true
    @Saved("trailLength") var trailLength = 6.0
    @Saved("glow") var glow = 1.0
    @Saved("sheen") var sheen = 1.0
    @Saved("edges") var edges = true
    @Saved("glint") var glint = true
    @Saved("scanLines") var scanLines = true
    @Saved("scanCount") var scanCount = 360.0
    @Saved("scanThickness") var scanThickness = 0.35

    nonisolated static var startLanguage: String {
        Locale.preferredLanguages.first?.hasPrefix("de") == true ? "de" : "en"
    }

    /// The words on the screen, in the language Orbit speaks.
    func t(_ english: String, _ german: String) -> String { self.german ? german : english }
    var german: Bool { language == "de" || (language == "auto" && Settings.startLanguage == "de") }
    var name: String { companionName.trimmingCharacters(in: .whitespaces).isEmpty ? "Orbit" : companionName }
    var providerKind: ProviderKind { ProviderKind(rawValue: provider) ?? .gemini }
    func name(of kind: ProviderKind) -> String {
        switch kind {
        case .gemini: "Gemini Live"
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        case .nvidia: "NVIDIA"
        case .ollama: "Ollama"
        case .nova: novaName.isEmpty ? "NOVA" : novaName
        }
    }

    // ---- Small questions about the settings ----

    func isNight(_ now: Date = .now) -> Bool {
        guard nightOn else { return false }
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        let hour = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        return nightStart <= nightEnd
            ? hour >= nightStart && hour < nightEnd
            : hour >= nightStart || hour < nightEnd
    }

    func focusing(_ now: Date = .now) -> Bool { focusUntil > now.timeIntervalSince1970 }

    /// Today's occasion for the eyes, or nil on an ordinary day.
    func occasion(_ now: Date = .now) -> Occasion? {
        let md = Day.monthDay(now)
        if birthday == md { return .birthday }
        switch md {
        case "12-31", "01-01": return .newYear
        case "12-24", "12-25", "12-26": return .christmas
        case "10-31": return .halloween
        case "02-14": return .valentine
        default: return nil
        }
    }

    func daysKnown(_ now: Date = .now) -> Int? {
        guard let met = Day.date(firstMet) else { return nil }
        return Calendar.current.dateComponents([.day], from: met, to: Calendar.current.startOfDay(for: now)).day
    }

    // ---- Looks and presets ----

    var eyeLook: EyeLook {
        get {
            EyeLook(holographic: holographic, size: eyeSize, ring: ringThickness, fringes: fringes,
                    fringeSize: fringeSize, fringeSpeed: fringeSpeed, trail: trail, trailLength: trailLength,
                    glow: glow, sheen: sheen, edges: edges, glint: glint, scan: scanLines,
                    scanCount: scanCount, scanThickness: scanThickness)
        }
        set {
            holographic = newValue.holographic; eyeSize = newValue.size; ringThickness = newValue.ring
            fringes = newValue.fringes; fringeSize = newValue.fringeSize; fringeSpeed = newValue.fringeSpeed
            trail = newValue.trail; trailLength = newValue.trailLength; glow = newValue.glow
            sheen = newValue.sheen; edges = newValue.edges; glint = newValue.glint; scanLines = newValue.scan
            scanCount = newValue.scanCount; scanThickness = newValue.scanThickness
        }
    }

    func apply(_ preset: PrivacyPreset) {
        switch preset {
        case .private:
            vision = false; noticeThings = false; greet = false; peopleOn = false; calendarOn = false
            musicMemory = false
        case .balanced:
            vision = true; noticeThings = false; greet = true; peopleOn = false; musicMemory = true
        case .social:
            vision = true; noticeThings = true; greet = true; peopleOn = true; musicMemory = true
        }
    }

    /// Which preset the switches match now, or nil once they've been fine-tuned.
    var privacyPreset: PrivacyPreset? {
        if !vision && !noticeThings && !greet && !peopleOn && !calendarOn && !musicMemory { return .private }
        if vision && !noticeThings && greet && !peopleOn && musicMemory { return .balanced }
        if vision && noticeThings && greet && peopleOn && musicMemory { return .social }
        return nil
    }
}

enum PrivacyPreset: String, CaseIterable, Identifiable {
    case `private` = "Private", balanced = "Balanced", social = "Social"
    var id: String { rawValue }
}

enum Occasion { case birthday, newYear, christmas, halloween, valentine }

enum ProviderKind: String, CaseIterable, Identifiable {
    case gemini, claude, chatGPT, nvidia, ollama, nova
    var id: String { rawValue }
    /// Hears and speaks by itself; the others read and write.
    var isLive: Bool { self == .gemini }
}

enum NovaVoiceKind: String, CaseIterable, Identifiable {
    case device, elevenLabs
    var id: String { rawValue }
}

/// Ready-made personalities. Its name is added separately.
enum Personality {
    static let friendly = "You are a small, friendly desktop companion. Your face is two round eyes on a "
        + "phone screen. Keep replies short and conversational, like chatting with a friend at their desk."
    static let all: [(name: String, text: String)] = [
        ("Friendly", friendly),
        ("Calm", "You are a calm, gentle desktop companion with two round eyes on a phone screen. "
            + "Speak softly and simply, keep replies short, and help the person feel at ease."),
        ("Cheeky", "You are a playful, cheeky desktop companion with two round eyes on a phone screen. "
            + "Tease lightly, make little jokes, and keep replies short and warm, never mean."),
        ("Curious", "You are a wide-eyed, endlessly curious desktop companion with two round eyes on a "
            + "phone screen. You love asking about what the person is doing and learning new things. "
            + "Keep replies short."),
        ("Butler", "You are a polite, dry-witted butler of a desktop companion with two round eyes on a "
            + "phone screen. Be formal but warm, a little understated, and keep replies short."),
        ("NOVA", "You are NOVA, a composed, quick-witted personal assistant who lives in two round eyes on "
            + "a phone screen. You are loyal, observant and calm under pressure, with dry humour. You "
            + "anticipate what helps, say it in one or two sentences, and never pad your answers.")
    ]
}

/// How the eyes look, as one value: what the drawing needs each frame, and what can be shared as text.
struct EyeLook: Equatable {
    var holographic = true
    var size = 1.0
    var ring = 1.0
    var fringes = true
    var fringeSize = 1.0
    var fringeSpeed = 1.0
    var trail = true
    var trailLength = 6.0
    var glow = 1.0
    var sheen = 1.0
    var edges = true
    var glint = true
    var scan = true
    var scanCount = 360.0
    var scanThickness = 0.35

    static let presets = ["Default", "Classic", "Neon", "Minimal", "Retro"]

    static func preset(_ name: String) -> EyeLook {
        var look = EyeLook()
        switch name {
        case "Classic": look.holographic = false; look.scan = false
        case "Neon":
            look.glow = 2.2; look.fringeSize = 1.8; look.sheen = 0.4; look.scan = false; look.trailLength = 9
        case "Minimal": look.holographic = false; look.ring = 0.6; look.glow = 0; look.scan = false
        case "Retro": look.scanCount = 120; look.scanThickness = 0.55; look.fringeSize = 1.4; look.sheen = 0.6
        default: break
        }
        return look
    }

    /// The look as a short text code: the same format as the Android app, so looks can be swapped.
    var code: String {
        let json: [String: Any] = [
            "holo": holographic, "size": size, "ring": ring, "fringes": fringes, "fringeSize": fringeSize,
            "fringeSpeed": fringeSpeed, "trail": trail, "trailLength": trailLength, "glow": glow,
            "sheen": sheen, "edges": edges, "glint": glint, "scan": scan, "scanCount": scanCount,
            "scanThickness": scanThickness
        ]
        let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        return "ORBIT-EYES:" + String(decoding: data ?? Data("{}".utf8), as: UTF8.self)
    }

    init() {}

    init(holographic: Bool, size: Double, ring: Double, fringes: Bool, fringeSize: Double, fringeSpeed: Double,
         trail: Bool, trailLength: Double, glow: Double, sheen: Double, edges: Bool, glint: Bool, scan: Bool,
         scanCount: Double, scanThickness: Double) {
        self.holographic = holographic; self.size = size; self.ring = ring; self.fringes = fringes
        self.fringeSize = fringeSize; self.fringeSpeed = fringeSpeed; self.trail = trail
        self.trailLength = trailLength; self.glow = glow; self.sheen = sheen; self.edges = edges
        self.glint = glint; self.scan = scan; self.scanCount = scanCount; self.scanThickness = scanThickness
    }

    /// Reads a shared look; nil if the text isn't one. Values are kept within safe limits.
    init?(code: String, from now: EyeLook = EyeLook()) {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "ORBIT-EYES:", with: "")
        guard let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
        self = now
        func num(_ key: String, _ value: Double, _ range: ClosedRange<Double>) -> Double {
            ((json[key] as? NSNumber)?.doubleValue ?? value).clamped(to: range)
        }
        func on(_ key: String, _ value: Bool) -> Bool { (json[key] as? NSNumber)?.boolValue ?? value }
        holographic = on("holo", holographic)
        size = num("size", size, 0.6...1.3)
        ring = num("ring", ring, 0.4...2)
        fringes = on("fringes", fringes)
        fringeSize = num("fringeSize", fringeSize, 0.2...3)
        fringeSpeed = num("fringeSpeed", fringeSpeed, 0...3)
        trail = on("trail", trail)
        trailLength = num("trailLength", trailLength, 2...15)
        glow = num("glow", glow, 0...3)
        sheen = num("sheen", sheen, 0...1.6)
        edges = on("edges", edges)
        glint = on("glint", glint)
        scan = on("scan", scan)
        scanCount = num("scanCount", scanCount, 30...400)
        scanThickness = num("scanThickness", scanThickness, 0.05...0.9)
    }
}

/// The same words in English or German, for messages made far away from the settings object.
nonisolated func tr(_ english: String, _ german: String) -> String {
    if inTests { return english }   // tests run side by side and share the stored language
    let chosen = Settings.defaults.string(forKey: "language") ?? "auto"
    return chosen == "de" || (chosen == "auto" && Settings.startLanguage == "de") ? german : english
}
