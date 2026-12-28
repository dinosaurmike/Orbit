import CoreVideo
import Foundation
import Vision

/// What a look through the camera found.
nonisolated enum Seen: Sendable {
    /// Coordinates -1…1 as you see the screen; width as a share of the picture.
    case face(x: Double, y: Double, width: Double, smile: Double)
    case nobody
    case moved(x: Double, y: Double)
    case gesture(HandShape)
    /// Numbers describing the face in front of it, for recognising people.
    case facePrint([Float])
    /// A hand over the camera: the quick "quiet!"
    case covered
}

/// Looks at camera frames, entirely on this iPhone, with Apple's Vision.
nonisolated final class FaceWatcher: @unchecked Sendable {   // `look` runs on the camera's queue only
    struct Plan: Sendable {
        var gap = 0.0                 // seconds between face checks (dozing, warm: fewer)
        var gestures = false
        var wantsPrint = false
        var movement = true
        var covered = true
    }
    let plan = Shared(Plan())
    private let tell: @Sendable (Seen) -> Void

    private let faces = VNDetectFaceRectanglesRequest()
    private let sequence = VNSequenceRequestHandler()
    private var lastFace = 0.0, lastGesture = 0.0, lastPrint = 0.0, lastSmile = 0.0, lastMotion = 0.0
    private var smile = 0.0, restingMouth = 0.0
    private var filter = GestureFilter()
    private var grid: [Int]?
    private var usualLight = 0.0, darkFrames = 0

    init(tell: @escaping @Sendable (Seen) -> Void) { self.tell = tell }

    func look(_ picture: CVPixelBuffer) {
        let now = uptime(), plan = plan.value
        guard now - lastFace >= max(plan.gap, 0.045) else { return }
        lastFace = now
        if plan.covered { checkCovered(picture) }

        try? sequence.perform([faces], on: picture)
        let face = (faces.results ?? []).max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
        if let face {
            let box = face.boundingBox
            if now - lastSmile > 0.2 { lastSmile = now; smile = readSmile(face, picture) }
            tell(.face(x: 1 - 2 * box.midX, y: 1 - 2 * box.midY, width: box.width, smile: smile))
            grid = nil
            if plan.wantsPrint && now - lastPrint > 1 { lastPrint = now; if let p = facePrint(box, picture) { tell(.facePrint(p)) } }
        } else {
            smile = 0
            tell(.nobody)
            if plan.movement && now - lastMotion > 0.1 { lastMotion = now; noticeMovement(picture) } else if !plan.movement { grid = nil }
        }
        if plan.gestures && now - lastGesture > 0.33 {
            lastGesture = now
            if let shape = filter.see(hand(picture), now: now) { tell(.gesture(shape)) }
        }
    }

    /// How much wider the mouth is than when resting (each person's own resting mouth, learned as it goes).
    private func readSmile(_ face: VNFaceObservation, _ picture: CVPixelBuffer) -> Double {
        let request = VNDetectFaceLandmarksRequest()
        request.inputFaceObservations = [face]
        try? sequence.perform([request], on: picture)
        guard let marks = (request.results?.first)?.landmarks, let lips = marks.outerLips?.normalizedPoints,
              let left = marks.leftEye?.normalizedPoints, let right = marks.rightEye?.normalizedPoints, lips.count > 3 else { return smile }
        func middle(_ p: [CGPoint]) -> CGPoint { CGPoint(x: p.map(\.x).reduce(0, +) / Double(p.count), y: p.map(\.y).reduce(0, +) / Double(p.count)) }
        let eyes = abs(middle(left).x - middle(right).x)
        guard eyes > 0.05 else { return smile }   // turned away
        let mouth = Double((lips.map(\.x).max()! - lips.map(\.x).min()!) / eyes)
        if restingMouth == 0 { restingMouth = mouth }
        restingMouth += (mouth - restingMouth) * (mouth < restingMouth ? 0.1 : 0.004)   // settles quickly to a relaxed mouth, slowly up
        return ((mouth / restingMouth - 1.08) / 0.17).clamped(to: 0...1)
    }

    private func hand(_ picture: CVPixelBuffer) -> HandShape? {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        try? VNImageRequestHandler(cvPixelBuffer: picture).perform([request])
        guard let hand = request.results?.first, let p = try? hand.recognizedPoints(.all) else { return nil }
        // Make distances the same across and up, whatever the picture's shape
        let wide = Double(CVPixelBufferGetWidth(picture)) / Double(CVPixelBufferGetHeight(picture))
        func at(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let q = p[joint], q.confidence > 0.4 else { return nil }
            return CGPoint(x: q.location.x * wide, y: q.location.y)
        }
        func finger(_ joint: VNHumanHandPoseObservation.JointName, _ tip: VNHumanHandPoseObservation.JointName) -> HandShape.Finger? {
            guard let a = at(joint), let b = at(tip) else { return nil }
            return .init(joint: a, tip: b)
        }
        guard let wrist = at(.wrist), let thumb = finger(.thumbMP, .thumbTip), let index = finger(.indexPIP, .indexTip),
              let middle = finger(.middlePIP, .middleTip), let ring = finger(.ringPIP, .ringTip), let little = finger(.littlePIP, .littleTip) else { return nil }
        return HandShape.read(wrist: wrist, thumb: thumb, index: index, middle: middle, ring: ring, little: little)
    }

    private func facePrint(_ box: CGRect, _ picture: CVPixelBuffer) -> [Float]? {
        // A bit around the face, so hair and face shape count too
        let area = box.insetBy(dx: -box.width * 0.25, dy: -box.height * 0.25).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard box.width > 0.06 else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.regionOfInterest = area
        request.imageCropAndScaleOption = .scaleFill
        try? VNImageRequestHandler(cvPixelBuffer: picture).perform([request])
        guard let print = request.results?.first, print.elementType == .float else { return nil }
        return print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// Average brightness (0…255) of small patches spread over the picture.
    private func patches(_ picture: CVPixelBuffer, _ cols: Int, _ rows: Int) -> [Int] {
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(picture, 0)?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let width = CVPixelBufferGetWidthOfPlane(picture, 0), height = CVPixelBufferGetHeightOfPlane(picture, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
        guard width > cols * 4, height > rows * 4 else { return [] }
        var out: [Int] = []
        out.reserveCapacity(cols * rows)
        for r in 0..<rows { for c in 0..<cols {
            let x = (c * 2 + 1) * width / (cols * 2), y = (r * 2 + 1) * height / (rows * 2)
            var sum = 0
            for dy in 0...1 { for dx in 0...1 { sum += Int(base[(y + dy * 2 - 1) * row + x + dx * 2 - 1]) } }
            out.append(sum / 4)
        } }
        return out
    }

    /// A small part of the picture changed (not all of it, which is just the light): glance there.
    private func noticeMovement(_ picture: CVPixelBuffer) {
        let new = patches(picture, 24, 18)
        defer { grid = new }
        if let old = grid, let spot = Self.movement(old, new, cols: 24, rows: 18) { tell(.moved(x: spot.x, y: spot.y)) }
    }

    static func movement(_ old: [Int], _ new: [Int], cols: Int, rows: Int) -> (x: Double, y: Double)? {
        guard old.count == cols * rows, new.count == old.count else { return nil }
        var count = 0, x = 0.0, y = 0.0
        for i in new.indices where abs(new[i] - old[i]) > 30 {   // a real change, not camera noise
            count += 1
            x += (Double(i % cols) + 0.5) / Double(cols)
            y += (Double(i / cols) + 0.5) / Double(rows)
        }
        guard count >= 6, Double(count) <= Double(new.count) * 0.35 else { return nil }
        return (1 - 2 * x / Double(count), 2 * y / Double(count) - 1)
    }

    private func checkCovered(_ picture: CVPixelBuffer) {
        let p = patches(picture, 8, 6)
        guard !p.isEmpty else { return }
        let light = Double(p.reduce(0, +)) / Double(p.count)
        if light > 30 { usualLight += (light - usualLight) * 0.05; darkFrames = 0; return }
        // Suddenly very dark in a lit room (not the lights going off slowly at night)
        darkFrames = light < 12 && usualLight > 45 ? darkFrames + 1 : 0
        if darkFrames == 5 { tell(.covered) }
    }
}
