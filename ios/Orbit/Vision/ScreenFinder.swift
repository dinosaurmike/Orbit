import Foundation

/// "Find my screen": the head turns in steps across its range, takes a photo at each, and asks Gemini which
/// one shows the computer screen; then looks closer around that spot. Needs the neck. About a minute.
final class ScreenFinder {
    typealias Pose = (pan: Double, tilt: Double)
    private(set) var busy = false
    private let settings: Settings
    private let neck: Neck
    var photo: (_ back: Bool) async -> Data? = { _ in nil }
    var askAboutPhotos: (_ question: String, _ photos: [Data]) async throws -> String = { _, _ in "" }
    var onStep: () -> Void = {}

    init(settings: Settings, neck: Neck) { self.settings = settings; self.neck = neck }

    /// Why it didn't work, or nil once it's pointing at the screen.
    func find() async -> String? {
        guard !busy else { return "I'm already looking" }
        busy = true
        defer { busy = false }
        let back = settings.screenBackCamera
        do {
            let range = settings.panRange, step = 2 * range / 6
            let tilts = Self.tilts(hanging: settings.hanging, back: back, up: settings.tiltUp, down: settings.tiltDown)
            // 1. A wide look round  2. closer, at that height  3. up and down
            let wide = tilts.rows.flatMap { tilt in (0...6).map { Pose(-range + Double($0) * step, tilt) } }
            guard let rough = try await pick(wide, back, "Which photo shows a computer screen or monitor? If several do, pick the one where it's biggest and nearest the middle.") else {
                neck.manualAim = nil
                return "I couldn't spot a screen anywhere I can turn to"
            }
            let near = [-0.5, -0.25, 0, 0.25, 0.5].map { Pose((rough.pan + $0 * step).clamped(to: -range...range), rough.tilt) }
            let side = try await pick(near, back, "Which photo shows the computer screen most squarely, closest to the middle of the photo from left to right?") ?? rough
            let best = try await pick(tilts.heights.map { Pose(side.pan, $0) }, back, "Which photo shows the computer screen most completely, closest to the middle of the photo from top to bottom?") ?? side
            neck.manualAim = best
            settings.screenPan = best.pan
            settings.screenTilt = best.tilt
            settings.screenSpotBack = back
            settings.screenSpotSet = true
            return nil
        } catch {
            neck.manualAim = nil
            return "something went wrong (\(error.localizedDescription))"
        }
    }

    private func pick(_ poses: [Pose], _ back: Bool, _ question: String) async throws -> Pose? {
        var photos: [Data] = [], taken: [Pose] = []
        for pose in poses {
            neck.manualAim = pose
            onStep()
            try await Task.sleep(for: .seconds(1.3))   // let the head get there
            if let photo = await photo(back) { photos.append(photo); taken.append(pose) }
        }
        guard !photos.isEmpty else { throw OrbitError(tr("the camera isn't available", "die Kamera ist nicht verfügbar")) }
        let answer = try await askAboutPhotos("These photos were taken by a small desk robot turning its head to look around a room. \(question) "
            + "Only choose a photo where you can clearly see a computer screen or monitor; never guess. Answer with just the photo number, or 0 if none clearly shows one.", photos)
        guard let number = answer.firstMatch(of: /\d+/).flatMap({ Int($0.0) }), number > 0 else { return nil }
        return taken[safe: number - 1]
    }

    /// The front camera looks the way the face does, the back one the opposite way. On the desk the screen
    /// is usually above Orbit; hanging, below it.
    static func tilts(hanging: Bool, back: Bool, up: Double, down: Double) -> (rows: [Double], heights: [Double]) {
        switch (hanging, back) {
        case (true, true): ([-up * 0.7, 0], [-up, -up * 0.7, -up * 0.4, 0, down * 0.4])
        case (true, false): ([down * 0.7, 0], [down, down * 0.7, down * 0.4, 0, -up * 0.3])
        case (false, true): ([down * 0.7, 0], [down, down * 0.7, down * 0.4, 0, -up * 0.4])
        case (false, false): ([0], [-up * 0.7, -up * 0.3, 0, down * 0.3])
        }
    }
}
