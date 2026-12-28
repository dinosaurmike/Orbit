import Foundation

// Expressions and idle moves: all of Orbit's little acts in one place. Ported one to one from the
// Android app's Expressions.kt, so a move added there can be added here the same way.
//
// To add your own: put an entry in `Moves.all` (how it looks, moment by moment) and, if it should
// happen by itself while Orbit is idle, in `Moves.idle`.

nonisolated struct Look: Equatable, Sendable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// A little glowing dot: where it is (-1..1) and how bright.
nonisolated struct Spark: Equatable, Sendable {
    var x: Double
    var y: Double
    var brightness: Double
    init(_ x: Double, _ y: Double, _ brightness: Double) { self.x = x; self.y = y; self.brightness = brightness }
}

/// Everything an expression can change for one moment. It starts from how the current mood looks
/// (size, openness, brightness); each move nudges only what it needs.
nonisolated struct Pose: Sendable {
    var grow: Double
    var squint: Double
    var glow: Double
    var look: Look?          // where to look (-1..1 each way), or nil = as usual
    var tilt = 0.0           // whole-face tilt, degrees
    var smile = 0.0          // 0..1: the rings open into happy arches
    var wink = 0.0           // 0..1: the right eye closes
    var winkLeft = 0.0       // 0..1: the left eye closes
    var glitch = 0.0         // 0..1: the hologram flickers and jumps
    var sideBoost = 0.0      // the left eye bigger than the right
    var shakeX = 0.0         // quick wobble side to side (head shake)
    var shakeY = 0.0         // ...and up and down (nod)
    var spark: Spark?
    var neckPan = 0.0        // extra neck turn, degrees
    var neckTilt = 0.0       // extra neck tilt, degrees (+ = down)

    init(grow: Double = 1, squint: Double = 1, glow: Double = 1) {
        self.grow = grow; self.squint = squint; self.glow = glow
    }
}

/// A move: given how far through it is (0..1), shape the pose.
typealias Move = @Sendable (_ progress: Double, _ pose: inout Pose) -> Void

private nonisolated let tau = 2 * Double.pi
private nonisolated func swell(_ p: Double) -> Double { sin(p * .pi) }         // 0 → 1 → 0
private nonisolated func wave(_ p: Double) -> Double { sin(p * 2 * tau) }      // two back-and-forths
private nonisolated func bump(_ p: Double, _ at: Double, _ width: Double) -> Double {
    max(1 - abs(p - at) / width, 0)                                // a short blip centred on `at`
}
/// Quick in, hold, quick out. Snappy changes read as expressions; slow ones look like fading.
private nonisolated func hold(_ p: Double, rise: Double = 0.1, fall: Double = 0.15) -> Double {
    let x = min(p / rise, (1 - p) / fall, 1).clamped(to: 0...1)
    return x * x * (3 - 2 * x)
}
private nonisolated extension Double {
    var atMost1: Double { min(self, 1) }
    var atLeast0: Double { max(self, 0) }
}

private nonisolated func lookAtScreen(_ p: Double, _ pose: inout Pose, _ side: Double) {
    pose.grow = 1.1
    pose.glow = 1
    pose.look = Look(side * 0.95, 0.15)
    pose.neckPan += side * 35 * swell(p)
}

/// Idle moves happen by themselves every half a minute or so. `withPerson`: true = only when it can
/// see you, false = only when nobody's there, nil = either. `weight`: how often it's picked.
/// `sounds`: when (0..1 through the move) and which.
struct IdleMove: Sendable {
    let name: String
    let ms: Int
    let weight: Int
    let withPerson: Bool?
    let sounds: [(at: Double, sound: Sound)]
    let onlyWhenCold: Bool

    init(_ name: String, ms: Int, weight: Int, withPerson: Bool?, sounds: [(Double, Sound)] = [], onlyWhenCold: Bool = false) {
        self.name = name; self.ms = ms; self.weight = weight; self.withPerson = withPerson
        self.sounds = sounds.map { (at: $0.0, sound: $0.1) }
        self.onlyWhenCold = onlyWhenCold
    }
}

nonisolated enum Moves {
    /// Feelings and gestures the AI can show while it talks.
    static let forConversation = ["happy", "surprised", "curious", "sad", "nod", "shake_head", "look_away", "wink", "content", "ponder"]
    static let usualMs = 2500
    /// How long some moves last, when not the usual.
    static func ms(_ name: String) -> Int { name == "wink" ? 650 : usualMs }

    static let all: [String: Move] = [
    // ----- Expressions Gemini can choose while it talks (listed in EXPRESSIONS) -----
    "happy": { p, pose in
        pose.squint = 0.75
        pose.smile = 1
        pose.neckTilt -= 6 * swell(p)          // perks up
    },
    "surprised": { p, pose in
        pose.grow = 1.25
        pose.squint = 1.1
        pose.neckTilt -= 8 * swell(p)          // pulls back
    },
    // Wake word: "perk" on the first sound of its name ("Or…"), before it's sure, like a dog's
    // ears; "wake" once it's sure. Both quick to rise, so the eyes answer as you speak.
    "perk": { p, pose in
        let k = hold(p, rise: 0.1, fall: 0.45)
        pose.grow *= 1 + 0.08 * k
        pose.glow *= 1 + 0.25 * k
        pose.neckTilt -= 3 * k
    },
    "wake": { p, pose in
        let k = hold(p, rise: 0.06, fall: 0.35)
        pose.grow *= 1 + 0.1 * k
        pose.glow *= 1 + 0.2 * k
        pose.tilt = 8 * k
        pose.neckTilt -= 4 * k
    },
    "curious": { p, pose in
        pose.tilt = 12
        pose.sideBoost = 0.12
        pose.neckPan += 6 * swell(p)
        pose.neckTilt -= 4 * swell(p)
    },
    "sad": { p, pose in
        pose.squint = 0.6
        pose.glow *= 0.75
        pose.look = Look(0, 0.6)
        pose.neckTilt += 14 * swell(p)         // droops
    },
    "nod": { p, pose in
        pose.shakeY = 0.45 * wave(p)
        pose.neckTilt += 10 * wave(p)
    },
    "shake_head": { p, pose in
        pose.shakeX = 0.6 * wave(p)
        pose.neckPan += 14 * wave(p)
    },
    "look_away": { p, pose in
        pose.look = Look(0.9, -0.2)
        pose.neckPan += 30 * swell(p)
    },
    // A quick, cheeky wink: snaps shut, holds a beat, opens, with a little head tilt
    "wink": { p, pose in
        let w = hold(p, rise: 0.15, fall: 0.35)
        pose.wink = w
        pose.tilt = 5 * w
        pose.sideBoost = 0.05 * w   // the open eye opens a touch wider
    },

    // ----- Things it does by itself -----
    // Taking a photo: eyes wide, looking straight ahead
    "looking": { _, pose in
        pose.grow = 1.15
        pose.glow = 1
        pose.look = Look(0, 0)
    },
    // Taking a photo of the desk: eyes wide, looking down (the neck tilts down separately)
    "looking_down": { _, pose in
        pose.grow = 1.1
        pose.glow = 1
        pose.look = Look(0, 1)
    },
    // Looking at your computer screen: a glance toward the computer (direction set in settings)
    // Looking around for the computer screen: eyes wide and steady while it takes photos
    "searching": { _, pose in
        pose.grow = 1.08
        pose.squint = 0.95
        pose.look = Look(0, 0)
    },
    // Looking at the screen with its own camera: the head turns there (Neck); eyes wide, ahead
    "looking_screen": { _, pose in
        pose.grow = 1.1
        pose.glow = 1
        pose.look = Look(0, 0)
    },
    "looking_screen_left": { p, pose in lookAtScreen(p, &pose, -1) },
    "looking_screen_right": { p, pose in lookAtScreen(p, &pose, 1) },
    // A reminder or timer: the rings pulse
    "alert": { p, pose in
        pose.grow = 1 + 0.14 * abs(sin(p * 3 * .pi))
        pose.glow = 1.15
        pose.neckTilt -= 5 * swell(p)
    },
    // Jumped at a noise
    "startled": { p, pose in
        pose.grow = 1.3
        pose.squint = 1.15
        pose.look = Look(0, -0.15)
        pose.neckTilt -= 10 * swell(p)
    },
    // A big yawn: eyes squeeze, the head tips back, then they open drowsily
    "yawn": { p, pose in
        pose.squint = p < 0.6 ? 0.22 : 0.22 + (p - 0.6) / 0.4 * 0.15
        pose.grow = 1 + 0.12 * swell(p)
        pose.look = Look(0, -0.3 * swell(p))
        pose.neckTilt -= 7 * swell(p)
    },
    // You're back! A glance away… a double-take… then a happy smile
    "double_take": { p, pose in
            if p < 0.25 {}
            else if p < 0.4 {
                pose.look = Look(0.7, 0.1)
                pose.neckPan += 15
            }
            else if p < 0.55 {
                pose.grow = 1.3
                pose.squint = 1.15
            }
            else {
                pose.squint = 0.75
                pose.smile = 1
            }
    },
    // Lost in thought about its hobby: gazing up and away
    "daydream": { p, pose in
        pose.squint = 0.85
        pose.glow *= 0.85
        pose.look = Look(-0.5, -0.6)
        pose.neckPan -= 12 * swell(p)
        pose.neckTilt -= 8 * swell(p)
    },
    // Its very first wake-up: eyes flutter open, look around in wonder, then at you
    "hatch": { p, pose in
        pose.glow = (0.3 + p * 1.4).atMost1
        pose.squint = {
            if p < 0.25 { return 0.04 }
            else if p < 0.32 { return 0.45 }
            else if p < 0.4 { return 0.08 }
            else if p < 0.6 { return 0.08 + (p - 0.4) / 0.2 }
            else { return 1.05 }
        }()
        if p > 0.4 { pose.grow = 1.08 }
            if p < 0.6 { pose.look = Look(0, 0) }
            else if p < 0.72 { pose.look = Look(-0.7, 0) }
            else if p < 0.84 { pose.look = Look(0.7, 0) }
            else { pose.tilt = 10 }
    },

    // ----- Reactions to you (petting, hand gestures, focus) -----
    // Stroked across the eyes: they close happily (with a purr)
    "petted": { p, pose in
        pose.squint = 0.35 + 0.2 * (1 - swell(p))
        pose.smile = 0.8 * hold(p)
        pose.tilt = 6 * swell(p)
        pose.neckTilt -= 4 * swell(p)
    },
    // You waved: a happy little wiggle back
    "wave_back": { p, pose in
        pose.smile = 0.7 * hold(p)
        pose.shakeX = 0.25 * sin(p * 3 * tau) * swell(p)
        pose.neckPan += 8 * sin(p * 3 * tau) * swell(p)
    },
    // "Shh" (a finger up): eyes narrow, a small quiet nod
    "shh": { p, pose in
        pose.squint = 0.6
        pose.glow *= 0.8
        pose.shakeY = 0.12 * sin(p * tau) * swell(p)
    },
    // A love sign: soft and happy
    "love": { p, pose in
        pose.smile = 0.9 * hold(p)
        pose.grow = 1 + 0.08 * swell(p)
        pose.glow *= 1.1
    },
    // Finishing a focus session: a proud little bounce
    "celebrate": { p, pose in
        pose.smile = 1
        pose.grow = 1 + 0.12 * abs(sin(p * 3 * .pi))
        pose.neckTilt -= 6 * abs(sin(p * 3 * .pi))
    },

    // ----- Idle moves (picked at random while it's idle; see IDLE_MOVES) -----
    // A slow, contented blink: how cats say "I like you"
    // ----- Rare and silly -----
    // The hologram glitches: the eyes flicker, jump and split into colours for a moment
    "glitch": { p, pose in
        pose.glitch = p < 0.8 ? 1 : ((1 - p) / 0.2).atLeast0
        if p > 0.85 { pose.smile = 0.3 * swell((p - 0.85) / 0.15) }  // "…that was weird"
    },
    // A blinking game with itself: left, right, left, right, faster and faster, then both
    // shut, and a dizzy little wobble
    "blink_game": { p, pose in
        if p < 0.7 {
            let q = p / 0.7
            let count = 11 * q * q  // speeding up
            let blink = sin(.pi * (count - count.rounded(.down)))
            if count.truncatingRemainder(dividingBy: 2) < 1 { pose.winkLeft = blink } else { pose.wink = blink }
        } else if p < 0.82 {
            pose.wink = 1
            pose.winkLeft = 1
        } else {
            let w = (1 - p) / 0.18
            pose.tilt = 9 * sin(p * 40) * w
            pose.shakeX = 0.15 * sin(p * 30) * w
            pose.smile = 0.5 * w
        }
    },
    // Eyes spin round twice, then wobble, dizzy
    "dizzy": { p, pose in
        if p < 0.55 {
            let angle = p / 0.55 * 2 * tau
            pose.look = Look(cos(angle) * 0.6, sin(angle) * 0.4)
            pose.neckPan += 6 * cos(angle)
        } else {
            let w = (1 - p) / 0.45
            pose.tilt = 12 * sin(p * 25) * w
            pose.squint = 0.8
            pose.look = Look(0, 0)
        }
    },
    // Boing: a springy squash and stretch
    "boing": { p, pose in
        let b = sin(p * .pi * 6) * exp(-3 * p)
        pose.grow = 1 + 0.22 * b
        pose.squint = 1 - 0.3 * b
        pose.neckTilt -= 5 * b
    },

    "slow_blink": { p, pose in
        pose.squint *= 1 - 0.9 * swell(p)
        pose.smile = 0.3 * swell(p)
    },
    // Just happy you're here
    "content": { p, pose in
        pose.smile = 0.6 * hold(p)
        pose.squint = 0.85
        pose.glow *= 1.05
    },
    // A little puzzled look at you
    "wonder": { p, pose in
        pose.tilt = -10 * swell(p)
        pose.sideBoost = -0.1 * swell(p)
        pose.neckPan -= 5 * swell(p)
    },
    // Thinking something over: eyes down and to the side, narrowed
    "ponder": { p, pose in
        pose.look = Look(-0.4, 0.5)
        pose.squint = 0.7
        pose.tilt = -6 * swell(p)
        pose.neckTilt += 5 * swell(p)
    },
    // Ah… ah… CHOO!
    "sneeze": { p, pose in
            if p < 0.45 {                           // the build-up
                pose.squint = 0.6 - 0.3 * (p / 0.45)
                pose.grow = 1 + 0.08 * (p / 0.45)
                pose.look = Look(0, -0.25 * (p / 0.45))
                pose.neckTilt -= 6 * (p / 0.45)
            }
            else if p < 0.58 {                           // CHOO
                pose.squint = 0.05
                pose.grow = 0.9
                pose.look = Look(0, 0.35)
                pose.neckTilt += 12
            }
            else { pose.squint *= 0.6 + 0.4 * ((p - 0.58) / 0.42) }  // recovering
    },
    // Hic! Hic! Hic!
    "hiccup": { p, pose in
        let hic = bump(p, 0.1, 0.06) + bump(p, 0.45, 0.06) + bump(p, 0.8, 0.06)
        pose.shakeY = -0.25 * hic
        pose.grow += 0.08 * hic
        pose.neckTilt -= 5 * hic
    },
    // A big stretch: tall, then wide, then settle
    "stretch": { p, pose in
            if p < 0.4 {
                pose.squint = 1 + 0.3 * swell(p / 0.4)
                pose.grow = 1 + 0.05 * swell(p / 0.4)
                pose.neckTilt -= 10 * swell(p / 0.4)
            }
            else if p < 0.8 {
                pose.squint = 1 - 0.4 * swell((p - 0.4) / 0.4)
                pose.grow = 1 + 0.12 * swell((p - 0.4) / 0.4)
            }
    },
    // A firefly drifts past; the eyes (and head) follow it until it's gone
    "firefly": { p, pose in
        let x = sin(p * tau * 1.3) * 0.8
        let y = -0.45 + 0.3 * sin(p * tau * 2.1)
        let brightness = min(p / 0.1, (1 - p) / 0.15, 1).atLeast0
        pose.spark = Spark(x, y, brightness)
        pose.look = Look(x * 0.9, y * 0.9)
        pose.grow = 1.08
        pose.neckPan += x * 15
        pose.neckTilt += y * 8
        if p > 0.85 { pose.smile = 0.5 * swell((p - 0.85) / 0.15) }
    },
    // Bored, nobody around: a slow roll of the eyes
    "roll_eyes": { p, pose in
        let angle = p * tau - .pi / 2
        pose.look = Look(cos(angle) * 0.7, sin(angle) * 0.5)
        pose.squint = 0.9
    },
    // Nobody around: small, careful peeking from side to side
    "peek": { p, pose in
        pose.grow = 0.75
        pose.glow *= 0.9
        pose.look = Look(sin(p * tau) * 0.9, 0.1)
        pose.neckPan += sin(p * tau) * 20
    },
    // Brr (only when it knows it's cold out)
    "shiver": { p, pose in
        pose.shakeX = 0.06 * sin(p * 60) * swell(p)
        pose.squint = 0.8
    }
    ]

    @MainActor static let idle: [IdleMove] = [
    IdleMove("slow_blink", ms: 2000, weight: 4, withPerson: true),
    IdleMove("content", ms: 3000, weight: 3, withPerson: true),
    IdleMove("wonder", ms: 2500, weight: 2, withPerson: true),
    IdleMove("ponder", ms: 3500, weight: 2, withPerson: nil),
    IdleMove("sneeze", ms: 1800, weight: 1, withPerson: nil, sounds: [(0.1, .sneeze)]),
    IdleMove("hiccup", ms: 2400, weight: 1, withPerson: nil,
        sounds: [(0.08, .hiccup), (0.43, .hiccup), (0.78, .hiccup)]
    ),
    IdleMove("stretch", ms: 2600, weight: 2, withPerson: nil, sounds: [(0.15, .stretch)]),
    IdleMove("firefly", ms: 6000, weight: 2, withPerson: nil),  // silent: the little light is enough
    IdleMove("roll_eyes", ms: 2600, weight: 2, withPerson: false),
    IdleMove("peek", ms: 3000, weight: 3, withPerson: false),
    IdleMove("shiver", ms: 1200, weight: 2, withPerson: nil, onlyWhenCold: true),
    // Rare and silly (short, silent)
    IdleMove("glitch", ms: 1300, weight: 1, withPerson: nil),
    IdleMove("blink_game", ms: 3000, weight: 1, withPerson: nil),
    IdleMove("dizzy", ms: 2600, weight: 1, withPerson: nil),
    IdleMove("boing", ms: 1400, weight: 1, withPerson: nil)
    ]
}
