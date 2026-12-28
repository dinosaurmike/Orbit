import Foundation

/// What the neck needs to know each moment besides where you are.
struct NeckInputs {
    var mood = Mood.idle
    var isPrivate = false
    var voiceLevel = 0.0
    var listenGlide = 1.0
    var expression: (name: String, progress: Double)?
    var musicBob = 0.0
    var musicSway = 0.0
}

/// The neck: a pan/tilt stand the phone sits on. This works out where the head should point (following
/// your face, acting out moods and expressions) and hands servo angles to `NeckLink`. With no neck
/// connected it still works everything out, which the Neck page shows.
///
/// The eyes lead and the head follows: small movements are left to the eyes, and the head only turns
/// once you're clearly off to one side, like a person would. Ported from the Android app's Neck.kt.
final class Neck {
    /// Where the head points, in degrees from straight ahead. + pan = the way the eyes move when they
    /// look right on screen; + tilt = down.
    private(set) var pan = 0.0
    private(set) var tilt = 0.0
    private(set) var doing = ""

    var holdStill = false                           // Neck page: straight ahead while adjusting
    var manualAim: (pan: Double, tilt: Double)?     // Neck page: moved by hand
    var send: (String) -> Void = { _ in }

    private let settings: Settings
    private let sight: Sight

    /// Roughly how far the front camera sees from the middle of the picture to its edge, in degrees.
    /// The camera sets these from its real field of view.
    var halfViewX = 35.0
    var halfViewY = 26.0

    /// The firmware's own hard limits (orbit_neck.ino). Never ask for more than the servos may do.
    static let panServo = 45.0...225.0
    static let tiltServo = 45.0...135.0

    private var aimPan = 0.0, aimTilt = 0.0, panSpeed = 0.0, tiltSpeed = 0.0
    private var followPan = 0.0, followTilt = 0.0, wasFollowing = false
    private var wanderPan = 0.0, wanderTilt = 0.0, nextWander = 0.0
    private var lastSent = "", lastSentAt = -100.0
    private var lastFaceX = 0.0, lostPan = 0.0, lostTilt = 0.0, seeing = false
    private var lastMood = Mood.idle, moodSince = 0.0
    private var voiceAim: (pan: Double, tilt: Double)?, voiceAimUntil = 0.0
    private var searchUntil = -1.0, searchStart = 0.0, searchFrom = 0.0, searchDir = 1.0
    private var centering = false, gentle = false
    private var lastDetection = -1
    private var glanceUntil = -1.0, nextGlance = 0.0, glancePan = 0.0, glanceTilt = 0.0
    private var motionSeen = -1.0, motionPan = 0.0, motionTilt = 0.0
    private var scanStart: Double?, scanFrom = 0.0, nextScan: Double?, scanDir = 1.0
    private var past: [(time: Double, pan: Double, tilt: Double)] = []   // the last second, for the camera's delay
    private var inputs = NeckInputs()
    private var now = 0.0

    init(settings: Settings, sight: Sight) {
        self.settings = settings
        self.sight = sight
    }

    private typealias Aim = (pan: Double, tilt: Double, rate: Double)
    private var panLimit: ClosedRange<Double> { -settings.panRange...settings.panRange }
    private var tiltLimit: ClosedRange<Double> { -settings.tiltUp...settings.tiltDown }
    private var seesFace: Bool { sight.seesFace(now) }
    private var everSeen: Bool { sight.detections > 0 }

    /// Called about 30 times a second; `dt` is the seconds since the last call.
    func step(dt: Double, now: Double = uptime(), inputs: NeckInputs) {
        self.now = now
        self.inputs = inputs
        if inputs.mood != lastMood { lastMood = inputs.mood; moodSince = now }
        if voiceAim != nil && (now > voiceAimUntil || inputs.mood == .asleep || inputs.mood == .dozing) { voiceAim = nil }
        let sees = seesFace
        if seeing && !sees { lostPan = aimPan; lostTilt = aimTilt }
        seeing = sees
        gentle = false
        let target = aim()
        wasFollowing = sees && target.pan == followPan && target.tilt == followTilt

        // Glide there on a spring with no overshoot. Its own unhurried moves are also speed- and
        // acceleration-limited, so the head drifts like a relaxed animal, never snaps.
        let step = min(dt, 0.05), w = 2 * target.rate
        let maxSpeed = gentle ? 30.0 : 220, maxAccel = (gentle ? 90.0 : 1500) * step
        panSpeed += ((w * w * (target.pan - aimPan) - 2 * w * panSpeed) * step).clamped(to: -maxAccel...maxAccel)
        tiltSpeed += ((w * w * (target.tilt - aimTilt) - 2 * w * tiltSpeed) * step).clamped(to: -maxAccel...maxAccel)
        panSpeed = panSpeed.clamped(to: -maxSpeed...maxSpeed)
        tiltSpeed = tiltSpeed.clamped(to: -maxSpeed...maxSpeed)
        aimPan = (aimPan + panSpeed * step).clamped(to: panLimit)
        aimTilt = (aimTilt + tiltSpeed * step).clamped(to: tiltLimit)

        // Moods and expressions add a gesture on top
        var gesturePan = 0.0, gestureTilt = 0.0
        if !holdStill && manualAim == nil {
            gestureTilt -= 4 * inputs.musicBob
            gesturePan += 7 * inputs.musicSway
            if inputs.mood == .speaking { gestureTilt -= 3 * inputs.voiceLevel }
            if inputs.mood == .listening || inputs.mood == .hearing { gestureTilt -= 2.5 * inputs.listenGlide }
            let shown = inputs.mood == .asleep || (inputs.mood == .dozing && inputs.expression?.name != "yawn") ? nil : inputs.expression
            if let shown {
                var pose = Pose()
                Moves.all[shown.name]?(shown.progress, &pose)
                gesturePan += pose.neckPan
                gestureTilt += pose.neckTilt
            }
        }
        pan = (aimPan + gesturePan).clamped(to: panLimit)
        tilt = (aimTilt + gestureTilt).clamped(to: tiltLimit)
        // Remember where the head really pointed, gestures included: the camera rides on the head, so
        // that's what each picture was taken from.
        past.append((now, pan, tilt))
        if past.count > 40 { past.removeFirst() }
        if settings.neckOn { sendPose() }
    }

    // MARK: Where to aim, and how quickly to get there

    private func aim() -> Aim {
        let mood = inputs.mood
        let range = settings.panRange
        // Falling asleep: the head goes down quickly but smoothly, then the sleepy drift takes over
        let settling = ((now - moodSince - 2.5) / 2).clamped(to: 0...1)
        let sinceFace = now - sight.lastSeen
        if holdStill { doing = "holding straight ahead"; return (0, 0, 2) }
        if let manualAim { doing = "moved by hand"; return (manualAim.pan, manualAim.tilt, 3) }
        if inputs.expression?.name == "looking_screen" {
            doing = "looking at your screen"
            return (settings.screenPan, settings.screenTilt, 4)
        }
        if inputs.expression?.name == "looking_down" { doing = "looking down at the desk"; return (aimPan, settings.tiltDown, 4) }
        if mood == .asleep && inputs.isPrivate {
            doing = "privacy: turned away"
            gentle = true
            return (range * 0.6, settings.tiltDown, 1.6)
        }
        if mood == .asleep {
            doing = "asleep"
            gentle = true
            let breath = sin(now / 5 * 2 * .pi)
            let beyond = abs(sight.rawX) < 0.2 ? 0 : sight.rawX - 0.2 * (sight.rawX < 0 ? -1 : 1)
            let toward = seesFace ? aimPan + beyond * halfViewX * 0.25 : aimPan * 0.7
            return (toward, settings.tiltDown * 0.3 + 1.5 * breath, mix(1.4, 0.4, settling))
        }
        if mood == .dozing {
            doing = "dozing"
            gentle = true
            return (sin(now * 0.05) * range * 0.4, settings.tiltDown * 0.5, mix(1.2, 0.5, settling))
        }
        if let voiceAim { doing = "looking where you asked"; return (voiceAim.pan, voiceAim.tilt, 2.5) }
        if now < searchUntil && !seesFace {
            // First a bit further the way you were last seen, then a slow sweep across
            doing = "looking for you"
            let t = now - searchStart
            let first = (searchFrom + searchDir * 25).clamped(to: panLimit)
            return (t < 2 ? first : first + (-searchDir * range - first) * min((t - 2) / 7, 1), 0, 1.6)
        }
        if seesFace { return watch() }
        if everSeen && sinceFace < 2.5 {
            doing = "lost you a moment ago: waiting"
            gentle = true
            return (lostPan, lostTilt, 1.5)
        }
        if everSeen && sinceFace < 7 && abs(lastFaceX) > 0.25 {
            doing = "looking the way you went"
            gentle = true
            return ((lostPan + (lastFaceX < 0 ? -25 : 25)).clamped(to: panLimit), lostTilt, 1.4)
        }
        if now - sight.motionAt < 2.5 && sinceFace > 1.5 {
            if sight.motionAt != motionSeen {
                motionSeen = sight.motionAt
                let then = pointing(at: sight.motionAt - 0.15)
                motionPan = (then.pan + sight.motionX * halfViewX * 0.8).clamped(to: panLimit)
                motionTilt = (then.tilt + sight.motionY * halfViewY * 0.6).clamped(to: tiltLimit)
            }
            doing = "something moved: having a look"
            gentle = true
            return (motionPan, motionTilt, 2)
        }
        gentle = true
        return scanOrWander(sinceFace)
    }

    /// Where the head was pointing at time t: the camera's picture is a moment old, so corrections are
    /// worked out from where the head was then (no overshoot).
    private func pointing(at t: Double) -> (pan: Double, tilt: Double) {
        guard let best = past.min(by: { abs($0.time - t) < abs($1.time - t) }) else { return (aimPan, aimTilt) }
        return (best.pan, best.tilt)
    }

    /// Watching you, like a dog. Near: it keeps you centred and only glances away now and then. Far off:
    /// it keeps a looser eye on you and does its own thing more.
    private func watch() -> Aim {
        if !wasFollowing && glanceUntil < now {
            followPan = aimPan
            followTilt = aimTilt
            centering = false
            nextGlance = now + .random(in: 30...90)
        }
        lastFaceX = sight.rawX
        let near = sight.size > 0.07
        let talking = inputs.mood != .idle
        let enter = settings.watchZone * (near || talking ? 1 : 2.5), exit = enter * 0.4
        // A fresh sighting, used once (but not while the head is swinging fast: that picture is blurred)
        if sight.detections != lastDetection && abs(panSpeed) < 60 && abs(tiltSpeed) < 60 {
            lastDetection = sight.detections
            let offX = abs(sight.rawX), offY = abs(sight.rawY)
            if !centering && (offX > enter || offY > enter * 1.3) { centering = true }
            if centering && offX < exit && offY < exit * 1.3 { centering = false }
            if centering {
                let then = pointing(at: now - 0.15)
                followPan = (followPan + (then.pan + sight.rawX * halfViewX - followPan) * 0.8).clamped(to: panLimit)
                followTilt = (followTilt + (then.tilt + sight.rawY * halfViewY - followTilt) * 0.8).clamped(to: tiltLimit)
            }
        }
        if !talking && now >= nextGlance && glanceUntil < now {
            glanceUntil = now + .random(in: 1.8...3.5)
            glancePan = (aimPan + (Bool.random() ? 1 : -1) * .random(in: 15...30)).clamped(to: panLimit)
            glanceTilt = (aimTilt + .random(in: -4.8...3.2)).clamped(to: tiltLimit)
            nextGlance = glanceUntil + (near ? .random(in: 45...120) : .random(in: 12...30))
        }
        if now < glanceUntil && !talking {
            doing = "glancing about (it'll look back at you)"
            return (glancePan, glanceTilt, 2)
        }
        doing = (near ? "watching you" : "keeping an eye on you (you're far off)") + (centering ? " · re-centring" : "")
        return (followPan, followTilt, 4.5 * settings.neckFollow)
    }

    /// Gone for a while: scan the room now and then, and in between do its own thing.
    private func scanOrWander(_ sinceFace: Double) -> Aim {
        let talking = inputs.mood != .idle
        if nextScan == nil { nextScan = now + 3 }
        if let next = nextScan, now >= next, scanStart ?? -1 < next {
            scanStart = now
            scanFrom = aimPan
            scanDir = lastFaceX < 0 ? -1 : 1
            let longGone = !everSeen || sinceFace > 300
            nextScan = now + 11 + (talking ? .random(in: 5...9) : longGone ? .random(in: 100...140) : .random(in: 25...45))
        }
        if let start = scanStart, now - start < 11 {
            // From where it's pointing to the side you were last seen on (4 s), then across (7 s)
            doing = "scanning the room for you"
            let t = now - start, edge = settings.panRange * 0.9
            let ease = { (x: Double) in (1 - cos(.pi * x)) / 2 }
            return (t < 4 ? scanFrom + (scanDir * edge - scanFrom) * ease(t / 4) : scanDir * edge * (1 - 2 * ease((t - 4) / 7)), -3, 3)
        }
        if talking { doing = "talking, can't see you: holding"; return (aimPan, aimTilt, 1) }
        if now >= nextWander {
            wanderPan = .random(in: -0.5...0.5) * settings.panRange
            wanderTilt = .random(in: -0.3...0.3) * settings.tiltUp
            nextWander = now + .random(in: 6...15)
        }
        doing = "nobody seen: doing its own thing"
        return (wanderPan, wanderTilt, 1.2)
    }

    // MARK: Asked to look somewhere

    /// "Look to your left", "look up a bit", "look at me": left and right as the person sees it. Holds
    /// there for 30 seconds, then goes back to watching them.
    func turn(_ direction: String, amount: String, now: Double = uptime()) {
        if direction == "me" || direction == "center" {
            voiceAim = nil
            if !sight.seesFace(now) {
                searchStart = now
                searchUntil = now + 10
                searchFrom = aimPan
                searchDir = lastFaceX < 0 ? -1 : 1
            }
            return
        }
        let from = voiceAim ?? (aimPan, aimTilt)
        let far = amount == "far", side = amount == "little" ? 10.0 : 25, upDown = amount == "little" ? 6.0 : 14
        var aim = from
        switch direction {
        case "left": aim.pan = far ? -settings.panRange : from.pan - side
        case "right": aim.pan = far ? settings.panRange : from.pan + side
        case "up": aim.tilt = far ? -settings.tiltUp : from.tilt - upDown
        case "down": aim.tilt = far ? settings.tiltDown : from.tilt + upDown
        default: return
        }
        voiceAim = (aim.pan.clamped(to: panLimit), aim.tilt.clamped(to: tiltLimit))
        voiceAimUntil = now + 30
    }

    /// Where the person is, in words, for the AI (from face tracking; no photo).
    func whereAreThey(now: Double = uptime()) -> String {
        if sight.seesFace(now) {
            let side = abs(sight.rawX) < 0.25 ? "right in front of you"
                : sight.rawX < 0 ? "in view, a little off to one side" : "in view, a little off to the other side"
            return "Yes: you can see a face right now, \(side)."
        }
        guard everSeen else { return "No: you can't see anyone right now, and haven't since you started." }
        let seconds = Int(now - sight.lastSeen)
        return "No: you can't see anyone right now (you last saw a face "
            + (seconds < 90 ? "\(seconds) seconds" : "\(seconds / 60) minutes") + " ago)."
    }

    // MARK: Servo angles

    /// A look (degrees from straight ahead) as a servo angle. Hanging upside down turns both servos over,
    /// so swapping them keeps every look the same way round for you.
    static func servoAngle(center: Double, look: Double, flip: Bool, hanging: Bool, limits: ClosedRange<Double> = 0...270) -> Double {
        (center + (flip != hanging ? -look : look)).clamped(to: limits)
    }

    static func command(pan: Double, tilt: Double) -> String {
        String(format: "M %.1f %.1f\n", locale: Locale(identifier: "en_US_POSIX"), pan, tilt)
    }

    /// Sends the pose when it has changed, or once a second so the ESP32 knows the phone is still there.
    private func sendPose() {
        let line = Self.command(
            pan: Self.servoAngle(center: settings.panCenter, look: pan, flip: settings.flipPan, hanging: settings.hanging, limits: Self.panServo),
            tilt: Self.servoAngle(center: settings.tiltCenter, look: tilt, flip: settings.flipTilt, hanging: settings.hanging, limits: Self.tiltServo))
        if line == lastSent && now - lastSentAt < 1 { return }
        lastSent = line
        lastSentAt = now
        send(line)
    }
}
