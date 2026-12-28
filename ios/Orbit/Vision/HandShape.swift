import CoreGraphics
import Foundation

/// Hand gestures worked out from where the finger joints are (Apple's hand pose, on this iPhone):
/// open hand → waves back, thumbs up → happy, thumbs down → sad, ✌ → wink, 🤟 → love, one finger up → "shh".
nonisolated enum HandShape: String, Sendable {
    case openPalm, thumbUp, thumbDown, victory, loveYou, fingerUp

    /// A finger's middle joint and tip, in picture coordinates with y going up.
    struct Finger: Sendable { var joint: CGPoint; var tip: CGPoint }

    static func read(wrist: CGPoint, thumb: Finger, index: Finger, middle: Finger, ring: Finger, little: Finger) -> HandShape? {
        func far(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
        let size = max(far(wrist, index.joint), far(wrist, middle.joint))
        guard size > 0.04 else { return nil }   // too far away to tell
        // Stretched out: the tip is clearly further from the wrist than the middle joint. Curled: clearly nearer or level.
        func out(_ f: Finger) -> Bool { far(wrist, f.tip) > far(wrist, f.joint) * 1.18 }
        func curled(_ f: Finger) -> Bool { far(wrist, f.tip) < far(wrist, f.joint) * 1.05 }
        let thumbOut = far(thumb.tip, index.joint) > size * 0.45

        if out(index), out(middle), out(ring), out(little) { return thumbOut || far(thumb.tip, little.joint) > size * 0.6 ? .openPalm : nil }
        if out(index), out(middle), curled(ring), curled(little) {
            return far(index.tip, middle.tip) > size * 0.22 ? .victory : nil
        }
        if out(index), curled(middle), curled(ring), out(little) { return thumbOut ? .loveYou : nil }
        if out(index), curled(middle), curled(ring), curled(little) {
            let up = index.tip.y - index.joint.y
            return up > abs(index.tip.x - index.joint.x) * 1.5 && !thumbOut ? .fingerUp : nil
        }
        if curled(index), curled(middle), curled(ring), curled(little) {
            let dy = thumb.tip.y - thumb.joint.y, dx = abs(thumb.tip.x - thumb.joint.x)
            guard far(thumb.tip, wrist) > size * 0.6, abs(dy) > dx * 1.2, abs(dy) > size * 0.2 else { return nil }
            // The thumb has to stick out past the fist, not lie across it
            let fist = [index, middle, ring, little].map(\.joint.y)
            if dy > 0 { return thumb.tip.y > fist.max()! + size * 0.12 ? .thumbUp : nil }
            return thumb.tip.y < fist.min()! - size * 0.12 ? .thumbDown : nil
        }
        return nil
    }
}

/// A gesture has to show up in two looks in a row (a passing hand doesn't count), at most every 3 seconds.
nonisolated struct GestureFilter {
    private var candidate: HandShape?
    private var firedAt = -100.0
    mutating func see(_ shape: HandShape?, now: Double) -> HandShape? {
        guard let shape, shape == candidate else { candidate = shape; return nil }
        guard now - firedAt >= 3 else { return nil }
        firedAt = now
        candidate = nil
        return shape
    }
}
