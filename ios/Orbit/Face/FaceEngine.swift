import SwiftUI

/// What the companion is doing right now. The eyes act it out.
enum Mood: Equatable {
    case idle        // no conversation open
    case listening   // conversation open, waiting for you to talk
    case hearing     // you're talking
    case thinking    // you stopped talking, waiting for the reply
    case speaking    // it's talking
    case dozing      // nobody around for a while: dim, half-closed, slowly drifting
    case asleep      // sleep or privacy sleep

    var inConversation: Bool { self == .listening || self == .hearing || self == .thinking || self == .speaking }
}

/// Everything the face needs to know at this moment. The face never reaches into the rest of the
/// app; that keeps it testable, and lets any AI provider drive it.
struct FaceInputs {
    var mood = Mood.idle
    var isPrivate = false
    var night = false
    var warm = false
    var offline = false
    var connectingFor = 0.0
    /// 0..1: how far the ease from "just woken" into "listening" is (1 = done)
    var listenGlide = 1.0
    var voiceLevel = 0.0
    var micLevel = 0.0
    var voiceThreshold = 0.1
    var conversationOpen = false

    // you
    var seesFace = false
    var faceX = 0.0
    var faceY = 0.0
    var smile = 0.0
    var motion: Look?             // something just moved there
    var idleFor = 0.0             // seconds since anyone was around
    var sinceArrival = 1000.0

    // what it's told to show
    var expression: (name: String, progress: Double)?
    var weatherStrength = 0.0
    var sky: Sky?
    var weatherView: WeatherView?
    var occasion: Occasion?
    var timerLeft: Double?
    var border: Color?
    var status = ""
    var caption = ""
    var captionAge = 1000.0

    // music
    var playing = false           // Orbit (or the Music app) is playing something
    var albumColor: Color?
    var sleepDim = 1.0            // a music sleep timer fades the eyes too
    var hearsMusic = false        // the beat finder hears music in the room
    var beat = 0.0
    var bpm = 0.0

    // settings
    var habits = true
    var smileBack = true
    var focusing = false
    var hushed = false
    var dozeAfter = 180.0
    var liveliness = 0.6
    var showHints = true
    var captionsOn = false
    var neckConnected = false
    var isCold = false
    var look = EyeLook()
}

/// The living part of the face: turns moods, expressions and what the camera sees into smoothly moving
/// eyes. `step` is called once per screen frame; it is pure arithmetic, with no timers of its own.
final class FaceEngine {
    // Where everything is now (read by the drawing)
    private(set) var grow = 1.0
    private(set) var squint = 1.0
    private(set) var glow = 0.0
    private(set) var tilt = 0.0
    private(set) var smile = 0.0
    private(set) var smileGoal = 0.0
    private(set) var shut = 0.0
    private(set) var wink = 0.0
    private(set) var winkLeft = 0.0
    private(set) var glitch = 0.0
    private(set) var sideBoost = 0.0
    private(set) var bounce = 0.0
    private(set) var syllable = 0.0
    private(set) var lookX = 0.0
    private(set) var lookY = 0.0
    private(set) var shake = Look(0, 0)
    private(set) var spark: Spark?
    private(set) var openLeft = 1.0
    private(set) var openRight = 1.0
    private(set) var sleepZ = 0.0
    private(set) var zoom = 0.0
    private(set) var thinking = 0.0
    private(set) var musicTint = 0.0
    private(set) var musicColor = Color.white
    private(set) var musicIcon = 0.0
    private(set) var borderColor = Color.white
    private(set) var borderStrength = 0.0
    private(set) var occasionStrength = 0.0
    private(set) var statusAlpha = 0.0
    private(set) var captionAlpha = 0.0
    private(set) var drowsy = 0.0
    private(set) var time = 0.0           // seconds since the face appeared; drives the shimmer
    private(set) var inputs = FaceInputs()
    private(set) var pose = Pose()
    var trails: [[EyeShape]] = [[], []]

    /// The face wants a sound, wants to do something by itself, or noticed someone.
    var onSound: (Sound, Double) -> Void = { _, _ in }
    var onExpression: (String, Int) -> Void = { _, _ in }
    var onWideAwake: () -> Void = {}

    private var random = SystemRandomNumberGenerator()
    private var started: Double?
    private var last = 0.0
    private var goalGrow = 1.0, goalSquint = 1.0, goalGlow = 1.0, goalTilt = 0.0, goalShut = 0.0
    private var goalWink = 0.0, goalWinkLeft = 0.0
    private var goalLook: Look?
    private var nextMood = 0.0
    private var lastMood = Mood.idle
    private var lastThinkSound = -100.0, lastStartle = -100.0
    private var quietLevel = 0.0
    private var smilingSince: Double?, lastVoiceAt = -100.0
    private var waitingSince: Double?
    private var yawned = false
    private var smileArriving = false, bounceAt: Double?
    private var voiceAverage = 0.0, lastSyllable = 0.0
    private var zoomProgress = 0.0
    private var status = "", statusChanged = 0.0
    // looking
    private var speedX = 0.0, speedY = 0.0, steadyX = 0.0, steadyY = 0.0
    private var sleepX = 0.0, sleepY = 0.3
    private var saccade = Look(0, 0), nextSaccade = 0.0
    private var glance = Look(0, 0), nextGlance = 0.0
    private var thinkingSince: Double?
    // blinking and idle moves
    private var blink: (start: Double, lead: Double, leftLeads: Bool, sleepy: Double?)?
    private var nextBlink = 3.0
    private var nextIdle = 20.0
    private var pendingSounds: [(at: Double, sound: Sound)] = []

    static let ponderAfter = 1.2
    static let introSeconds = 1.4

    /// How far to ease toward a goal in one frame. `rate` is the share per 1/30 s, so motion is equally
    /// fast at 20, 60 or 120 frames a second.
    static func easing(_ rate: Double, _ ms: Double) -> Double { 1 - pow(1 - rate, ms / 33) }

    /// Moves everything on to `now`. `read` is asked for fresh inputs about 30 times a second.
    func step(now: Double, read: () -> FaceInputs) {
        if started == nil { started = now; last = now; statusChanged = now }
        time = now - started!
        let ms = ((now - last) * 1000).clamped(to: 1...100)
        last = now
        if time >= nextMood {
            nextMood = time + 0.030
            inputs = read()
            decide()
            idleMoves()
        }
        blinking()
        ease(ms)
        looking(ms / 1000)
        while let next = pendingSounds.first, next.at <= time {
            onSound(next.sound, 0.45)
            pendingSounds.removeFirst()
        }
    }

    // MARK: About 30 times a second: what should the eyes be doing?

    private func decide() {
        let i = inputs
        let mood = i.mood
        if mood != lastMood { moodChanged(from: lastMood, to: mood); lastMood = mood }

        // A sudden loud noise while it's quiet: it jumps
        if i.habits && !i.conversationOpen && (mood == .idle || mood == .dozing) {
            if i.micLevel > 0.8 && quietLevel < 0.12 && time - lastStartle > 20 {
                lastStartle = time
                onExpression("startled", 900)
                onSound(.startle, 0.5)
                onWideAwake()
            }
            quietLevel += (i.micLevel - quietLevel) * 0.05
        }

        let waiting = mood == .thinking || i.connectingFor > 2.5
        if !waiting { waitingSince = nil } else if waitingSince == nil { waitingSince = time }
        occasionStrength = i.occasion == nil || mood == .asleep ? 0 : {
            let t = min(time - Self.introSeconds, i.sinceArrival)
            return min(t, (16 - t) / 1.5, 1).clamped(to: 0...1)
        }()
        if let border = i.border { borderColor = border }
        borderStrength += ((i.border == nil ? 0 : 1) - borderStrength) * 0.08
        if i.status != status { status = i.status; statusChanged = time }
        // Fully visible for 6 seconds after a change, then gone (nothing stays lit for hours)
        statusAlpha = i.showHints ? (1 - (time - statusChanged - 6)).clamped(to: 0...1) : 0
        captionAlpha = i.captionsOn && !i.caption.isEmpty ? (1 - (i.captionAge - 3)).clamped(to: 0...1) : 0

        var g: Double, s: Double, b: Double
        switch mood {
        case .idle: (g, s, b) = (1, 1, 1)
        case .listening: (g, s, b) = (1.06, 1, 1)
        case .hearing: (g, s, b) = (1.06 + 0.12 * i.micLevel, 1, 1)
        case .thinking: (g, s, b) = (0.95, 0.75, 0.9)
        case .speaking: (g, s, b) = (1 + 0.05 * i.voiceLevel, 1 - 0.12 * i.voiceLevel, 1)
        case .dozing: (g, s, b) = (0.9, 0.55, 0.3)
        case .asleep:
            let breath = sin(time / 5 * 2 * .pi)   // one breath every 5 seconds
            (g, s, b) = (1 + 0.04 * breath, 0.5 + 0.03 * breath, 0.32 + 0.1 * breath)
            if i.isPrivate { b *= 0.7 }
        }
        let gliding = i.listenGlide < 1 && (mood == .listening || mood == .hearing)
        if gliding {
            g = 1 + (g - 1) * i.listenGlide
            s = 1 + (s - 1) * i.listenGlide
            b = 1 + (b - 1) * i.listenGlide
        }
        sleepZ += ((mood == .asleep ? 1 : 0) - sleepZ) * 0.04

        // Not while asleep; only a yawn while dozing
        let shown = mood == .asleep || (mood == .dozing && i.expression?.name != "yawn") ? nil : i.expression
        let hour = Calendar.current.component(.hour, from: .now)
        if mood == .idle || mood == .listening {
            if (6...9).contains(hour) { b *= 1.05 }
            if hour >= 22 || hour < 5 { s *= 0.9 }
        }
        // You're talking nearby (not to it): it perks up and listens in
        let listeningIn = i.habits && mood == .idle && i.seesFace && i.micLevel > i.voiceThreshold
        if listeningIn { g *= 1.05 }
        // Music playing: bob along to the beat
        let bobbing = i.habits && mood == .idle && shown == nil && !i.focusing && i.hearsMusic
        let slow = bobbing && i.bpm < 85
        if bobbing { g *= 1 + (i.bpm > 125 ? 0.09 : 0.06) * i.beat }
        if slow { s *= 0.82 }
        if let color = i.albumColor, i.playing { musicColor = color }
        b *= i.sleepDim
        if i.focusing && mood == .idle { b *= 0.85 }

        // The expression or idle move shapes the pose
        var pose = Pose(grow: g, squint: s, glow: b)
        if let shown { Moves.all[shown.name]?(shown.progress, &pose) }
        self.pose = pose
        (g, s, b) = (pose.grow, pose.squint, pose.glow)
        goalTilt = shown == nil && listeningIn ? 5 : pose.tilt

        // You're smiling at it: it smiles back. A talking mouth looks like a smile to the camera, so only
        // a smile held for a second while you're quiet counts.
        if i.micLevel > i.voiceThreshold || mood == .hearing { lastVoiceAt = time }
        let smiling = i.seesFace && i.smile > 0.7 && time - lastVoiceAt > 1.5
        if !smiling { smilingSince = nil } else if smilingSince == nil { smilingSince = time }
        let back = i.smileBack && shown == nil && mood != .asleep && mood != .dozing && (smilingSince.map { time - $0 > 1 } ?? false)
        smileGoal = back ? max(pose.smile, 0.75) : slow && shown == nil ? 0.3 : pose.smile
        goalWink = pose.wink
        goalWinkLeft = pose.winkLeft
        glitch = pose.glitch
        sideBoost = pose.sideBoost
        goalLook = pose.look
        // With a neck, the head does the nodding, so the eyes only join in a little
        let share = i.neckConnected ? 0.25 : 1
        shake = Look(pose.shakeX * share, pose.shakeY * share)
        spark = pose.spark
        goalShut = mood == .asleep || mood == .dozing ? 1 : 0

        // Getting sleepy in the last 40 seconds before dozing: heavy lids, slow blinks and a yawn
        drowsy = mood == .idle && !i.conversationOpen && !i.seesFace ? ((i.idleFor - (i.dozeAfter - 40)) / 40).clamped(to: 0...1) : 0
        if drowsy > 0 {
            s *= 1 - 0.35 * drowsy
            b *= 1 - 0.3 * drowsy
            if drowsy > 0.6 && !yawned && i.habits {
                yawned = true
                onSound(.yawn, 0.7)
                onExpression("yawn", 2400)
            }
        } else if mood != .dozing {
            yawned = false
        }
        if i.night && mood != .asleep { b *= 0.3 }
        if i.warm && mood != .asleep { b *= 0.5 }
        (goalGrow, goalSquint, goalGlow) = (g, s, b)
    }

    private func moodChanged(from old: Mood, to new: Mood) {
        if old == .asleep { onSound(.chirp, 1) }
        else if new == .asleep { onSound(.sigh, 1) }
        else if new == .dozing { return }                       // it already yawned while getting sleepy
        else if old == .dozing && new == .idle { if time - lastStartle > 2 { onSound(.chirp, 0.6) } }
        else if old == .idle && new == .listening { onSound(.listen, 1) }
        else if old.inConversation && new == .idle { onSound(.end, 1) }
        else if new == .thinking && time - lastThinkSound > 4 {
            lastThinkSound = time
            onSound(.think, 0.5)
        }
    }

    // MARK: Every frame: ease toward it

    private func ease(_ ms: Double) {
        let e = { (rate: Double) in Self.easing(rate, ms) }
        grow += (goalGrow - grow) * e(0.3)
        squint += (goalSquint - squint) * e(0.3)
        glow += (goalGlow - glow) * e(0.15)
        tilt += (goalTilt - tilt) * e(0.25)
        smile += (smileGoal - smile) * e(0.55)
        // Dozing off: the eyes close slowly; falling asleep on purpose is quicker
        shut += (goalShut - shut) * e(inputs.mood == .dozing && goalShut > shut ? 0.025 : 0.35)
        wink += (goalWink - wink) * e(0.65)
        winkLeft += (goalWinkLeft - winkLeft) * e(0.65)
        // When a smile has nearly arrived: a quick, fading bounce
        if smileGoal < 0.3 { smileArriving = false } else if smileGoal > 0.5 && smile < 0.3 { smileArriving = true }
        if smileArriving && smile > smileGoal - 0.08 { smileArriving = false; bounceAt = time }
        if let at = bounceAt, time - at < 0.5 { bounce = exp(-(time - at) * 7) * sin((time - at) * 2 * .pi * 5.5) } else { bounce = 0 }
        // Each time its voice jumps up (a new syllable), the eyes give a small lift
        let voice = inputs.mood == .speaking ? inputs.voiceLevel : 0
        voiceAverage += (voice - voiceAverage) * e(0.12)
        if voice - voiceAverage > 0.1 && time - lastSyllable > 0.12 { syllable = 1; lastSyllable = time }
        syllable *= exp(-ms / 110)
        thinking += (((waitingSince.map { time - $0 > 0.3 } ?? false) ? 1 : 0) - thinking) * e(0.2)
        let awake = inputs.mood != .asleep
        musicTint += ((inputs.playing && inputs.albumColor != nil && awake ? 1 : 0) - musicTint) * e(0.05)
        musicIcon += ((inputs.playing && awake ? 1 : 0) - musicIcon) * e(0.12)
        let goal = inputs.weatherView != nil ? 1.0 : 0
        zoomProgress = goal > zoomProgress ? min(zoomProgress + ms / 900, goal) : max(zoomProgress - ms / 900, goal)
        zoom = smoothStep(zoomProgress)
    }

    // MARK: Blinking, every 2 to 6 seconds

    private func blinking() {
        if blink == nil && time >= nextBlink {
            nextBlink = time + (drowsy > 0 ? .random(in: 2.5...4.5) : .random(in: 2...6))
            guard inputs.mood != .asleep, inputs.mood != .dozing, inputs.weatherView == nil else { return }
            // Real eyes never blink exactly together: one leads by a few hundredths of a second
            blink = (time, .random(in: 0.015...0.045), Bool.random(), drowsy > 0 ? drowsy : nil)
        }
        guard let b = blink else { openLeft = 1; openRight = 1; return }
        let t = time - b.start
        func open(_ t: Double) -> Double {
            guard t > 0 else { return 1 }
            if let sleepy = b.sleepy {  // slow, heavy, lingering shut
                let pause = 0.25 + sleepy * 0.4
                if t < 0.42 { return 1 - 0.96 * smoothStep(t / 0.42) }
                if t < 0.42 + pause { return 0.04 }
                return min(0.04 + 0.96 * smoothStep((t - 0.42 - pause) / 0.6), 1)
            }
            return t < 0.09 ? 1 - smoothStep(t / 0.09) : smoothStep((t - 0.09) / 0.14)
        }
        let lead = open(t), follow = b.sleepy == nil ? open(t - b.lead) : lead
        (openLeft, openRight) = b.leftLeads ? (lead, follow) : (follow, lead)
        if t > (b.sleepy == nil ? 0.3 : 1.7) { blink = nil }
    }

    // MARK: Where to look

    private func looking(_ dt: Double) {
        let i = inputs
        if i.mood == .thinking { if thinkingSince == nil { thinkingSince = time } } else { thinkingSince = nil }
        let pondering = thinkingSince.map { time - $0 > Self.ponderAfter } ?? false
        if time >= nextSaccade {   // tiny eye flicks while watching you, like real eyes
            saccade = i.habits ? Look(.random(in: -0.03...0.03), .random(in: -0.025...0.025)) : Look(0, 0)
            nextSaccade = time + .random(in: 1.5...4.5)
        }
        var stiffness = 191.0, damping = 23.5   // a calm, unhurried follow with a whisper of overshoot
        let target: Look
        if let goalLook {
            target = goalLook
        } else if pondering {
            target = Look(0.35, -0.45)
        } else if i.mood == .asleep {
            // Low, drifting very slowly so the screen doesn't burn in overnight, and turning sleepily toward you
            let drift = Look(sin(time * 0.03) * 0.5, 0.3 + sin(time * 0.021) * 0.2)
            let want = i.seesFace && !i.isPrivate ? Look(i.faceX * 0.45 + drift.x * 0.2, 0.15 + i.faceY * 0.2) : drift
            let k = 1 - exp(-dt / 3)
            sleepX += (want.x - sleepX) * k
            sleepY += (want.y - sleepY) * k
            target = Look(sleepX, sleepY)
        } else if i.mood == .dozing {
            target = Look(sin(time * 0.05) * 0.8, sin(time * 0.037) * 0.6)
        } else if i.seesFace {
            // Follow you, but let small wobbles in the face detection pass
            let dx = i.faceX - steadyX, dy = i.faceY - steadyY
            if abs(dx) > 0.04 { steadyX += dx - 0.04 * (dx < 0 ? -1 : 1) }
            if abs(dy) > 0.04 { steadyY += dy - 0.04 * (dy < 0 ? -1 : 1) }
            target = Look(steadyX + saccade.x, steadyY + saccade.y)
        } else if i.mood != .idle {
            target = Look(0, 0)
        } else if i.habits, let motion = i.motion {
            target = motion
        } else {
            // Nothing going on: an unhurried look somewhere now and then, resting there a while
            if time >= nextGlance {
                glance = Double.random(in: 0...1) < 0.35 ? Look(0, 0) : Look(.random(in: -0.75...0.75), .random(in: -0.2...0.2))
                nextGlance = time + .random(in: 6...14)
            }
            target = glance
            stiffness = 60
            damping = 13.2
        }
        let step = min(dt, 0.05)
        // Two half steps, so the spring stays steady when the screen runs slowly to save power
        for _ in 0..<2 {
            speedX += (stiffness * (target.x - lookX) - damping * speedX) * step / 2
            speedY += (stiffness * (target.y - lookY) - damping * speedY) * step / 2
            lookX += speedX * step / 2
            lookY += speedY * step / 2
        }
    }

    // MARK: Idle moves: every half a minute or so, a little something of its own

    private func idleMoves() {
        let i = inputs
        guard i.habits, i.mood == .idle, !i.conversationOpen, i.expression == nil, !i.focusing, !i.hearsMusic, !i.hushed else {
            nextIdle = max(nextIdle, time + 8)
            return
        }
        guard time >= nextIdle else { return }
        let choices = Moves.idle.filter { ($0.withPerson == nil || $0.withPerson == i.seesFace) && (!$0.onlyWhenCold || i.isCold) }
        var pick = Int.random(in: 0..<max(choices.reduce(0) { $0 + $1.weight }, 1))
        for move in choices {
            pick -= move.weight
            if pick < 0 {
                onExpression(move.name, move.ms)
                pendingSounds = move.sounds.map { (at: time + $0.at * Double(move.ms) / 1000, sound: $0.sound) }
                break
            }
        }
        let pace = (1.9 - 1.5 * i.liveliness).clamped(to: 0.4...2)
        nextIdle = time + (i.seesFace ? .random(in: 25...70) : .random(in: 15...45)) * pace
    }

    // MARK: Drawing

    func draw(_ g: inout GraphicsContext, size: CGSize, scale: Double) {
        let look = inputs.look
        let base = min(size.height, size.width * 0.76)
        if time < Self.introSeconds {
            drawIntro(g, size: size, base: base, look: look)
        } else {
            drawEyes(g, size: size, base: base, look: look)
        }
        if look.scan { g.scanLines(size: size, spacing: size.height / look.scanCount, thickness: look.scanThickness, scale: scale) }
        guard time >= Self.introSeconds else { return }
        let lit = glow.clamped(to: 0.5...1)
        if borderStrength > 0.01 { g.screenBorder(borderColor, size: size, strength: borderStrength * lit, width: 18, corner: 52) }
        let corner = CGPoint(x: size.width - 64, y: 34)
        if inputs.offline {
            g.offlineIcon(corner, 14)
        } else {
            if thinking > 0.01 { g.thinkingComet(corner, 9, time: time, strength: thinking) }
            let bars = musicIcon * (1 - thinking)
            if bars > 0.01 {
                g.musicBars(corner, 10, time: time, strength: bars * lit, beat: inputs.hearsMusic ? inputs.beat : 0,
                            color: musicTint > 0.05 ? musicColor : Color(hex: 0xBFF6FF))
            }
        }
    }

    private func remember(_ eye: EyeShape, _ index: Int, _ look: EyeLook) {
        trails[index].append(eye)
        if trails[index].count > Int(look.trailLength) { trails[index].removeFirst(trails[index].count - Int(look.trailLength)) }
    }

    private func drawEyes(_ g: GraphicsContext, size: CGSize, base: Double, look: EyeLook) {
        let eyeUnit = base * 0.42
        // Weather view: the eyes look straight ahead, grow and come together; expressions fade out
        let lx = (lookX + shake.x).clamped(to: -1.2...1.2) * (1 - zoom)
        let ly = (lookY + shake.y).clamped(to: -1.2...1.2) * (1 - zoom)
        let eyeSize = eyeUnit * look.size * mix(grow, 1, zoom) * (1 + 1.6 * zoom)
        let ringWidth = eyeUnit * 0.15 * look.ring * (1 + 0.3 * zoom)
        let turn = abs(lx)
        let gap = eyeSize * (0.7 - 0.25 * turn) * (1 - 0.85 * zoom)
        let flat = 1 - 0.35 * abs(ly)
        // Keep both eyes, including their glow, on screen, so the edge never cuts the glow off
        let reach = inputs.timerLeft != nil ? ringWidth * 1.9 : look.holographic ? ringWidth * 1.4 : ringWidth * 0.6
        let tallest = eyeSize * flat * max(squint, 1) * (1 + 0.15 * turn + sideBoost)
        let roomY = max(size.height / 2 - tallest / 2 - reach, 0)
        let roomX = max(size.width / 2 - gap / 2 - eyeSize - reach, 0)
        let cx = size.width / 2 + (lx * size.width * 0.22).clamped(to: -roomX...roomX)
        let cy = size.height / 2 + (ly * size.height * 0.32).clamped(to: -roomY...roomY)
        let smiling = smile * (1 - zoom)
        let lids = 1 - 0.85 * sin(.pi * shut)
        let arch = smoothStep((shut - 0.4) / 0.2)
        let dim = min(glow, 1)

        var eyes = g
        eyes.translateBy(x: cx, y: cy)
        eyes.rotate(by: .degrees((tilt + 3 * bounce) * (1 - zoom)))
        eyes.translateBy(x: -cx, y: -cy)
        for (index, side) in [-1.0, 1.0].enumerated() {
            let sideScale = 1 - 0.15 * lx * side - sideBoost * (1 - zoom) * side
            let winking = 1 - 0.95 * (side == 1 ? wink : winkLeft)
            let pop = 1 - 0.35 * min(abs(smileGoal - smile), 1) * (1 - zoom)
            let height = max(eyeSize * sideScale * flat * mix(squint, 1, zoom) * (side == -1 ? openLeft : openRight)
                * winking * pop * lids * (1 + 0.1 * syllable), 1)
            // A glitch: the eye jumps about in little steps, like a flickering projector
            var jumpX = 0.0, jumpY = 0.0
            if glitch > 0.01 {
                let step = (time * 16).rounded(.down), h = hash(step * 1.37 + side * 7.1)
                if h > 0.4 { jumpX = (h - 0.7) * eyeSize * 0.6 * glitch }
                if h > 0.85 { jumpY = (hash(step + 3.3) - 0.5) * eyeSize * 0.5 * glitch }
            }
            let eye = EyeShape(
                x: cx + side * (gap / 2 + eyeSize / 2) + jumpX,
                y: cy + height * 0.3 * smiling + height * 0.35 * arch - bounce * eyeSize * 0.06 + jumpY,
                width: eyeSize * sideScale * (1 - 0.3 * turn) * (1 + 0.1 * smiling),
                height: height * (1 - 0.4 * smiling),
                sweep: 360 - max(200 * smiling, 220 * arch))
            eyes.eye(eye, trail: trails[index], ringWidth: ringWidth * (1 - 0.6 * shut), brightness: glow * (1 + 0.2 * syllable),
                     time: time, side: side, look: look)
            if glitch > 0.01 && jumpX != 0 {
                let split = ringWidth * 1.4 * glitch
                eyes.ring(eye, Ink.cyan, width: ringWidth * 0.8, alpha: 0.7 * glitch, dx: -split)
                eyes.ring(eye, Ink.magenta, width: ringWidth * 0.8, alpha: 0.7 * glitch, dx: split)
            }
            if musicTint > 0.01 { eyes.tint(eye, ringWidth: ringWidth, musicColor, strength: musicTint * (1 - zoom) * dim) }
            if zoom > 0.01, let view = inputs.weatherView ?? lastView {
                lastView = view
                let lit = glow.clamped(to: 0.5...1)
                eyes.tint(eye, ringWidth: ringWidth, view.sky.tint, strength: 0.6 * zoom * lit)
                let inside = ((zoom - 0.55) / 0.45).clamped(to: 0...1) * lit
                let room = min(eye.width, eye.height) / 2 - ringWidth * 1.3
                if side == -1 {
                    eyes.weatherIcon(CGPoint(x: eye.x, y: eye.y), room, view.sky, time: time, alpha: inside)
                } else {
                    eyes.temperature(CGPoint(x: eye.x, y: eye.y), room: room, view: view, alpha: inside)
                }
            }
            if inputs.weatherStrength > 0, zoom < 0.01, let sky = inputs.sky {
                eyes.weather(eye, ringWidth: ringWidth, sky, strength: inputs.weatherStrength * dim, time: time, side: side)
            }
            if let kind = inputs.occasion, occasionStrength > 0 {
                eyes.occasion(eye, ringWidth: ringWidth, kind, strength: occasionStrength * dim, time: time, side: side)
            }
            if side == 1, let left = inputs.timerLeft { eyes.timerRing(eye, ringWidth: ringWidth, left: left, time: time, brightness: glow) }
            if side == 1, sleepZ > 0.01 { eyes.sleepZs(eye, eyeSize: eyeSize, ringWidth: ringWidth, time: time, strength: sleepZ) }
            remember(eye, index, look)
        }
        if let spark, spark.brightness > 0.01 {
            let c = CGPoint(x: size.width / 2 + spark.x * size.width * 0.4, y: size.height / 2 + spark.y * size.height * 0.4)
            g.halo(c, ringWidth * 1.2, Color(hex: 0xFFF3A0), alpha: 0.5 * spark.brightness)
            g.fill(circle(c, ringWidth * 0.18), Color(hex: 0xFFFBE0), alpha: spark.brightness)
        }
    }
    private var lastView: WeatherView?

    /// Start-up: a moon orbits a planet, then the orbit flattens out and the two settle side by side as
    /// the eyes, exactly where the eyes rest, so the hand-over is seamless.
    private func drawIntro(_ g: GraphicsContext, size: CGSize, base: Double, look: EyeLook) {
        let progress = (time / Self.introSeconds).clamped(to: 0...1)
        let fadeIn = min(progress / 0.15, 1)
        let settle = smoothStep((progress - 0.55) / 0.45)
        let eyeSize = base * 0.42 * look.size, ringWidth = base * 0.42 * 0.15 * look.ring
        let mid = CGPoint(x: size.width / 2, y: size.height / 2), rest = eyeSize * 0.85
        let planet = EyeShape(x: mid.x - rest * settle, y: mid.y, width: eyeSize, height: eyeSize)
        let angle = 2 * .pi * 1.25 * (progress - 1) + 0.3
        let inFront = sin(angle) > 0 || settle > 0.5
        let moonSize = mix(eyeSize * 0.3 * (0.75 + 0.25 * sin(angle)), eyeSize, settle)
        let moon = EyeShape(x: mix(planet.x + cos(angle) * eyeSize * 1.05, mid.x + rest, settle),
                            y: mix(planet.y + sin(angle) * eyeSize * 0.28, mid.y, settle), width: moonSize, height: moonSize)
        var c = g
        c.translateBy(x: mid.x, y: mid.y)
        c.rotate(by: .degrees(-15 * (1 - settle)))
        c.translateBy(x: -mid.x, y: -mid.y)
        let drawMoon = {
            c.eye(moon, trail: self.trails[1], ringWidth: mix(ringWidth * 0.5, ringWidth, settle),
                  brightness: fadeIn * (inFront ? 1 : 0.7), time: self.time, side: 1, look: look)
        }
        if !inFront {
            drawMoon()
            c.fill(circle(CGPoint(x: planet.x, y: planet.y), eyeSize / 2), with: .color(.black))
        }
        c.eye(planet, trail: trails[0], ringWidth: ringWidth, brightness: fadeIn, time: time, side: -1, look: look)
        if inFront { drawMoon() }
        remember(planet, 0, look)
        remember(moon, 1, look)
        glow = max(glow, fadeIn)
    }
}
