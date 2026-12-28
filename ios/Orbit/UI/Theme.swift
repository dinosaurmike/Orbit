import SwiftUI

/// The settings' colours, the same as in the Android app, and the few shared pieces pages are built from.
enum Theme {
    static let accent = Color(hex: 0x5CE1FF)
    static let ink = Color(hex: 0xF2F4F7)
    static let muted = Color(hex: 0x9AA3B3)
    static let backdrop = Color(hex: 0x08090C)
    static let panel = Color(hex: 0x14171E)
    static let good = Color(hex: 0x4CD98A)
    static let warn = Color(hex: 0xFFB84D)
    static let bad = Color(hex: 0xFF6B78)
}

/// A switch with a sentence saying what it does.
struct Choice: View {
    let title: String
    var about = ""
    @Binding var on: Bool

    init(_ title: String, _ about: String = "", _ on: Binding<Bool>) { self.title = title; self.about = about; _on = on }

    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(Theme.ink)
                if !about.isEmpty { Text(about).font(.footnote).foregroundStyle(Theme.muted) }
            }
        }
        .listRowBackground(Theme.panel)
    }
}

/// A slider that always shows its value in words.
struct Amount: View {
    let title: String
    var about = ""
    let shown: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?

    init(_ title: String, _ about: String = "", _ shown: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double? = nil) {
        self.title = title; self.about = about; self.shown = shown; _value = value; self.range = range; self.step = step
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).foregroundStyle(Theme.ink)
                Spacer()
                Text(shown).foregroundStyle(Theme.muted).monospacedDigit()
            }
            if !about.isEmpty { Text(about).font(.footnote).foregroundStyle(Theme.muted) }
            Group {
                if let step { Slider(value: $value, in: range, step: step) } else { Slider(value: $value, in: range) }
            }
            .accessibilityLabel(title)
            .accessibilityValue(shown)
        }
        .listRowBackground(Theme.panel)
    }
}

/// Text you type, with its name above it.
struct Field: View {
    let title: String
    var about = ""
    var prompt = ""
    var secret = false
    var keyboard = UIKeyboardType.default
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(Theme.ink)
            if !about.isEmpty { Text(about).font(.footnote).foregroundStyle(Theme.muted) }
            HStack {
                Group {
                    if secret { SecureField(prompt, text: $text) } else { TextField(prompt, text: $text) }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(keyboard)
                .textContentType(secret ? .oneTimeCode : nil)   // so iOS doesn't offer to save an API key as a password
                .padding(.vertical, 8)
                .accessibilityLabel(title)
                if secret {   // Apple's own button: pasting needs no extra question
                    PasteButton(payloadType: String.self) { items in
                        let new = items.first ?? ""
                        Task { @MainActor in text = new }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                }
            }
        }
        .listRowBackground(Theme.panel)
    }
}

/// A line of small text explaining something.
struct Note: View {
    let text: String
    var color = Theme.muted
    init(_ text: String, _ color: Color = Theme.muted) { self.text = text; self.color = color }
    var body: some View { Text(text).font(.footnote).foregroundStyle(color).listRowBackground(Theme.panel).textSelection(.enabled) }
}

/// A button that does something over the network, and shows how it went.
struct TryButton: View {
    let title: String
    let run: () async throws -> String
    @State private var busy = false
    @State private var result = ""
    @State private var failed = false

    init(_ title: String, run: @escaping () async throws -> String) { self.title = title; self.run = run }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                busy = true
                result = ""
                Task {
                    do { result = try await run(); failed = false } catch { result = error.localizedDescription; failed = true }
                    busy = false
                }
            } label: {
                HStack(spacing: 8) { Text(title); if busy { ProgressView().controlSize(.small) } }
            }
            .disabled(busy)
            if !result.isEmpty { Text(result).font(.footnote).foregroundStyle(failed ? Theme.bad : Theme.good) }
        }
        .listRowBackground(Theme.panel)
    }
}

/// A button that deletes something: it asks first, and says what goes.
struct DeleteButton: View {
    let title: String
    let question: String
    let settings: Settings
    let run: () -> Void
    @State private var asking = false

    init(_ title: String, _ question: String, _ settings: Settings, run: @escaping () -> Void) {
        self.title = title; self.question = question; self.settings = settings; self.run = run
    }

    var body: some View {
        Button(title, role: .destructive) { asking = true }
            .listRowBackground(Theme.panel)
            .confirmationDialog(question, isPresented: $asking, titleVisibility: .visible) {
                Button(title, role: .destructive, action: run)
                Button(settings.t("Cancel", "Abbrechen"), role: .cancel) {}
            }
    }
}

/// Orbit's eyes, small and alive, showing the look you're choosing.
struct EyePreview: View {
    let companion: Companion
    @State private var face = FaceEngine()
    @Environment(\.displayScale) private var scale

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas(opaque: true) { context, size in
                _ = timeline.date
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                face.step(now: uptime()) {
                    var i = FaceInputs()
                    i.look = companion.settings.eyeLook
                    i.expression = companion.expressing
                    i.liveliness = 0.6
                    i.dozeAfter = 1e6
                    i.showHints = false
                    return i
                }
                face.draw(&context, size: size, scale: scale)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Opens this app's page in iOS's Settings, the only place a refused permission can be changed.
@MainActor func openSystemSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}
