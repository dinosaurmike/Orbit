import Foundation
import Testing
@testable import Orbit

@MainActor struct MoveTests {
    /// Every expression from start to finish: finite, on the screen, and never swinging the neck round.
    @Test(arguments: Moves.all.keys.sorted()) func staysInRange(name: String) throws {
        let move = try #require(Moves.all[name])
        for i in 0...40 {
            let p = Double(i) / 40
            var pose = Pose(grow: 1, squint: 1, glow: 1)
            move(p, &pose)
            let numbers = [pose.grow, pose.squint, pose.glow, pose.tilt, pose.smile, pose.wink, pose.winkLeft, pose.glitch, pose.sideBoost, pose.shakeX, pose.shakeY, pose.neckPan, pose.neckTilt]
            #expect(!numbers.contains { !$0.isFinite }, "\(p)")
            for part in [pose.smile, pose.wink, pose.winkLeft, pose.glitch] { #expect(part >= -1e-4 && part <= 1 + 1e-4, "\(p)") }
            #expect(pose.grow > 0 && pose.grow < 3 && pose.glow > -1e-4 && pose.glow <= 10)
            if let look = pose.look { #expect(abs(look.x) <= 1.0001 && abs(look.y) <= 1.0001) }
            if let spark = pose.spark { #expect(abs(spark.x) <= 1.2 && abs(spark.y) <= 1.2 && spark.brightness > -1e-4 && spark.brightness <= 1.0001) }
            #expect(abs(pose.neckPan) <= 40 && abs(pose.neckTilt) <= 30)
        }
    }

    @Test func everythingTheAIOrTheEyesPickExists() {
        for name in Moves.forConversation { #expect(Moves.all[name] != nil, "\(name)") }
        for idle in Moves.idle { #expect(Moves.all[idle.name] != nil, "\(idle.name)"); #expect(idle.weight > 0) }
        #expect(Set(Moves.idle.map(\.name)).count == Moves.idle.count)
        for kind in AgentKind.allCases { #expect(Moves.all[kind.move] != nil, "\(kind.move)") }
    }
}

@MainActor struct LookTests {
    @Test func aSharedLookComesBackTheSame() {
        for name in EyeLook.presets {
            let look = EyeLook.preset(name)
            #expect(EyeLook(code: look.code) == look, "\(name)")
        }
    }
    @Test func nonsenseIsRefusedAndExtremesAreTamed() {
        #expect(EyeLook(code: "hello") == nil)
        #expect(EyeLook(code: #"ORBIT-EYES:{"size":99,"glow":-5}"#).map { [$0.size, $0.glow] } == [1.3, 0])
    }
}

@MainActor @Suite(.serialized) struct NeckTests {
    private func make() -> (Neck, Sight, Settings) {
        let settings = freshSettings(), sight = Sight()
        settings.neckOn = true
        return (Neck(settings: settings, sight: sight), sight, settings)
    }

    @Test func hangingTurnsBothServosOver() {
        #expect(Neck.servoAngle(center: 135, look: 10, flip: false, hanging: false) == 145)
        #expect(Neck.servoAngle(center: 135, look: 10, flip: false, hanging: true) == 125)
        #expect(Neck.servoAngle(center: 135, look: 10, flip: true, hanging: false) == 125)
        #expect(Neck.servoAngle(center: 135, look: 10, flip: true, hanging: true) == 145)
        #expect(Neck.servoAngle(center: 90, look: 0, flip: false, hanging: true) == 90)
    }

    @Test func theCommandIsTheFirmwaresOwn() { #expect(Neck.command(pan: 135, tilt: 87.25) == "M 135.0 87.2\n" || Neck.command(pan: 135, tilt: 87.25) == "M 135.0 87.3\n") }

    /// Asked for far too much by hand, with the widest settings and an off-centre neck: still within your
    /// limits, and never past the servos' own.
    @Test func neverPastTheLimits() throws {
        let (neck, _, s) = make()
        s.panRange = 90; s.tiltUp = 40; s.tiltDown = 45; s.panCenter = 180; s.tiltCenter = 130
        var sent: [String] = []
        neck.send = { sent.append($0) }
        for (pan, tilt) in [(500.0, 500.0), (-500, -500)] {
            neck.manualAim = (pan, tilt)
            for i in 0..<300 { neck.step(dt: 1 / 30, now: 1000 + Double(i) / 30, inputs: NeckInputs()) }
            #expect(abs(neck.pan) <= 90 && neck.tilt <= 45 && neck.tilt >= -40)
        }
        #expect(!sent.isEmpty)
        for line in sent {
            let n = line.dropFirst(2).split(separator: " ").compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            try #require(n.count == 2)
            #expect(Neck.panServo.contains(n[0]) && Neck.tiltServo.contains(n[1]), "\(line)")
        }
    }

    @Test func movesSmoothlyWithoutOvershoot() {
        let (neck, _, _) = make()
        neck.manualAim = (30, 10)
        var last = 0.0, most = 0.0, jump = 0.0
        for i in 0..<240 {
            neck.step(dt: 1 / 30, now: 1000 + Double(i) / 30, inputs: NeckInputs())
            jump = max(jump, abs(neck.pan - last)); last = neck.pan; most = max(most, neck.pan)
        }
        #expect(abs(neck.pan - 30) < 0.5)
        #expect(most < 31)
        #expect(jump < 220.0 / 30 + 0.1)
    }

    /// Your face off to one side of the picture: the head turns that way, and you end up near the middle.
    @Test func followsAFace() {
        let (neck, sight, _) = make()
        let you = 25.0   // degrees to the side
        var t = 1000.0
        for _ in 0..<300 {
            t += 1 / 30
            let offset = ((you - neck.pan) / neck.halfViewX).clamped(to: -1...1)
            sight.update(rawX: offset, rawY: 0, size: 0.12, smile: 0, gainX: 1, gainY: 1, now: t)
            var inputs = NeckInputs(); inputs.mood = .listening
            neck.step(dt: 1 / 30, now: t, inputs: inputs)
        }
        #expect(abs(neck.pan - you) < 12, "points at \(neck.pan)")
    }
}

@MainActor struct ScreenSearchTests {
    @Test func looksWhereAScreenUsuallyIs() {
        let desk = ScreenFinder.tilts(hanging: false, back: true, up: 15, down: 25)
        #expect(desk.rows[0] > 0 && desk.heights[0] == 25)
        let hungBack = ScreenFinder.tilts(hanging: true, back: true, up: 15, down: 25)
        #expect(hungBack.rows[0] < 0 && hungBack.heights[0] == -15)
        let hungFront = ScreenFinder.tilts(hanging: true, back: false, up: 15, down: 25)
        #expect(hungFront.rows[0] > 0 && hungFront.heights[0] == 25)
        for hanging in [true, false] { for back in [true, false] {
            let t = ScreenFinder.tilts(hanging: hanging, back: back, up: 15, down: 25)
            #expect((t.rows + t.heights).allSatisfy { (-15...25).contains($0) } && t.rows.contains(0))
        } }
    }
}

@MainActor struct GestureTests {
    private func hand(_ up: [Bool], thumb: CGPoint = CGPoint(x: 0.42, y: 0.33)) -> HandShape? {
        func finger(_ i: Int) -> HandShape.Finger {
            let x = 0.44 + Double(i) * 0.05 + (up[i] ? Double(i) * 0.02 : 0)
            return .init(joint: CGPoint(x: x, y: 0.4), tip: CGPoint(x: x + (up[i] ? Double(i - 1) * 0.03 : 0), y: up[i] ? 0.6 : 0.3))
        }
        return HandShape.read(wrist: CGPoint(x: 0.5, y: 0.2), thumb: .init(joint: CGPoint(x: 0.44, y: 0.32), tip: thumb), index: finger(0), middle: finger(1), ring: finger(2), little: finger(3))
    }
    @Test func readsHands() {
        #expect(hand([true, true, true, true], thumb: CGPoint(x: 0.3, y: 0.4)) == .openPalm)
        #expect(hand([true, false, false, false], thumb: CGPoint(x: 0.47, y: 0.36)) == .fingerUp)
        #expect(hand([true, true, false, false]) == .victory)
        #expect(hand([false, false, false, false], thumb: CGPoint(x: 0.44, y: 0.55)) == .thumbUp)
        #expect(hand([false, false, false, false]) == nil)   // a fist says nothing
    }
    @Test func onlyAHeldGestureCounts() {
        var filter = GestureFilter()
        #expect(filter.see(.thumbUp, now: 0) == nil)
        #expect(filter.see(nil, now: 0.2) == nil)
        #expect(filter.see(.thumbUp, now: 0.4) == nil)
        #expect(filter.see(.thumbUp, now: 0.6) == .thumbUp)
        #expect(filter.see(.thumbUp, now: 0.8) == nil)
        #expect(filter.see(.thumbUp, now: 1) == nil)          // not again within 3 seconds
    }
    @Test func aStrangerIsNobody() {
        #expect(People.who([1, 0, 0], [("A", [1, 0.05, 0]), ("B", [0, 1, 0])]) == "A")
        #expect(People.who([0.5, 0.5, 0.7], [("A", [1, 0, 0]), ("B", [0, 1, 0])]) == nil)
        #expect(People.who([1, 0, 0], [("A", [1, 0.02, 0]), ("Twin", [1, 0, 0.02])]) == nil)   // too close to call
    }
}
