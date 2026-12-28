import Foundation

/// What the camera last saw, shared by the eyes and the neck. Times are `uptime()` seconds.
/// Coordinates run -1 (left/up) to 1 (right/down), as you see the screen.
final class Sight {
    var x = 0.0
    var y = 0.0
    /// Where the face really is in the picture, before the eyes' "follow" settings exaggerate it.
    var rawX = 0.0
    var rawY = 0.0
    var lastSeen = -1000.0
    /// When someone was last around: seen, or touching the screen.
    var lastAround = uptime()
    var motionX = 0.0
    var motionY = 0.0
    var motionAt = -1000.0
    var smile = 0.0
    /// The face's width as a share of the picture's (bigger = closer).
    var size = 0.0
    /// Goes up by one with each new sighting, so the neck uses each once.
    var detections = 0
    var arrivedAt = -1000.0

    func moved(x: Double, y: Double, now: Double = uptime()) {
        // At most one glance every 4 seconds, so flickering light can't make the eyes dart about
        guard now - motionAt >= 4 else { return }
        motionX = x.clamped(to: -1...1)
        motionY = y.clamped(to: -1...1)
        motionAt = now
    }

    func update(rawX: Double, rawY: Double, size: Double, smile: Double, gainX: Double, gainY: Double, now: Double = uptime()) {
        self.rawX = rawX.clamped(to: -1...1)
        self.rawY = rawY.clamped(to: -1...1)
        x = (rawX * gainX).clamped(to: -1...1)
        y = (rawY * gainY).clamped(to: -1...1)
        self.size = size
        self.smile = smile
        lastSeen = now
        lastAround = now
        detections += 1
    }

    func touched(now: Double = uptime()) { lastAround = now }
    func seesFace(_ now: Double = uptime()) -> Bool { now - lastSeen < 1 }
}
