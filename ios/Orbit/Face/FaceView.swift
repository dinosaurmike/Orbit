import SwiftUI

/// The whole screen while Orbit is awake: the eyes, its captions and the fading tap hints.
struct FaceView: View {
    let companion: Companion
    @Environment(\.displayScale) private var scale
    @State private var tapped: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            // Asleep or dozing, 20 frames a second are plenty and keep the phone cool
            TimelineView(.animation(minimumInterval: companion.restful ? 1.0 / 20 : nil)) { timeline in
                let face = companion.face
                ZStack {
                    Canvas(opaque: true, rendersAsynchronously: false) { context, size in
                        // `timeline.date` makes this run each frame; the engine keeps its own steady clock
                        _ = timeline.date
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                        companion.stepFace()
                        face.draw(&context, size: size, scale: scale)
                    }
                    words(face)
                }
            }
            .contentShape(Rectangle())
            .gesture(strokes(width: geo.size.width))
            .onTapGesture { tap() }
            .onLongPressGesture(minimumDuration: 0.55) { companion.openSettings() }
        }
        .background(.black)
        .ignoresSafeArea()
        .accessibilityElement()
        .accessibilityLabel(Text(companion.accessibilityState))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { companion.tapped() }
        .accessibilityAction(named: Text("Sleep or wake")) { companion.doubleTapped() }
        .accessibilityAction(named: Text("Settings")) { companion.openSettings() }
    }

    /// One tap talks, two put it to sleep. Waiting 0.28 s for a second tap is what tells them apart;
    /// the eyes answer the first touch at once, so it doesn't feel slow.
    private func tap() {
        if let waiting = tapped {
            waiting.cancel()
            tapped = nil
            companion.doubleTapped()
            return
        }
        companion.touched()
        tapped = Task {
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            tapped = nil
            companion.tapped()
        }
    }

    /// A stroke across the eyes (a third of the screen or more): a pet, or a skip with music on.
    private func strokes(width: Double) -> some Gesture {
        DragGesture(minimumDistance: 30).onEnded { drag in
            if abs(drag.translation.width) > width * 0.3 { companion.stroked(forward: drag.translation.width > 0) }
        }
    }

    @ViewBuilder private func words(_ face: FaceEngine) -> some View {
        let hint = companion.hint
        if face.captionAlpha > 0 {
            VStack {
                Spacer()
                Text(face.inputs.caption)
                    .font(.system(size: 20))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .foregroundStyle(.white.opacity(0.85 * face.captionAlpha))
                    .padding(.horizontal, 80)
                    .padding(.bottom, 40)
            }
        }
        if face.statusAlpha > 0 {
            HStack {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(hint.taps, id: \.word) { tap in
                        HStack(spacing: 0) {
                            Text(tap.symbol).font(.system(size: 22, weight: .black)).frame(width: 34, alignment: .leading)
                            Text(tap.word).font(.system(size: 15, weight: .bold))
                        }
                    }
                }
                .foregroundStyle(Color(hex: 0xC3CBD9).opacity(0.9 * face.statusAlpha))
                .padding(.leading, 64)   // beside the eyes, clear of the Dynamic Island
                Spacer()
            }
            VStack {
                Spacer()
                Text(hint.message)
                    .font(.system(size: 14))
                    .foregroundStyle(.gray.opacity(face.statusAlpha))
                    .padding(.bottom, 14)
            }
        }
    }
}

/// The small text around the eyes: what taps do, and what's going on. Both fade after a few seconds.
struct Hint: Equatable {
    struct Tap: Equatable { var symbol: String; var word: String }
    var taps: [Tap] = []
    var message = ""
    var key: String { taps.map(\.word).joined(separator: "|") + "·" + message }
}
