import SwiftUI

/// The first-time setup, a step at a time. Every step can be skipped; everything here is also in settings.
struct WelcomeView: View {
    let companion: Companion
    @Bindable var settings: Settings
    @State private var step = 0
    @State private var mic = Companion.micAllowed
    @State private var camera = Camera.allowed
    @State private var speech = SpeechEar.allowed
    @State private var typing = false   // the keyboard leaves room for the field only
    private let last = 5

    var body: some View {
        let s = settings
        HStack(spacing: 24) {
            EyePreview(companion: companion).clipShape(.rect(cornerRadius: 24)).frame(maxWidth: 270).padding(.vertical, 12)
            VStack(alignment: .leading, spacing: 10) {
                if !typing {
                    HStack {
                        HStack(spacing: 6) {
                            ForEach(0...last, id: \.self) { i in Capsule().fill(i <= step ? Theme.accent : Theme.panel).frame(width: i == step ? 22 : 7, height: 7) }
                        }
                        .accessibilityElement()
                        .accessibilityLabel(s.t("Step \(step + 1) of \(last + 1)", "Schritt \(step + 1) von \(last + 1)"))
                        Spacer()
                        if step < last { Button(s.t("Skip setup", "Überspringen")) { finish() }.foregroundStyle(Theme.muted).frame(minHeight: 44) }
                    }
                    Text(title).font(.title.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(text).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Form { content }.scrollContentBackground(.hidden).contentMargins(.top, 0, for: .scrollContent).contentMargins(.horizontal, 0, for: .scrollContent).id(step)
                if !typing {
                    HStack {
                        if step > 0 { Button(s.t("Back", "Zurück")) { step -= 1 }.foregroundStyle(Theme.muted).frame(minWidth: 60, minHeight: 44) }
                        Spacer()
                        Button { if step < last { step += 1 } else { finish() } } label: { Text(next).font(.headline).foregroundStyle(.black).frame(minWidth: 150, minHeight: 34) }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.backdrop.ignoresSafeArea())
        .tint(Theme.accent)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    private func finish() {
        settings.setupDone = true
        companion.setupFinished()
    }

    private var hasBrain: Bool { companion.aiProblem == nil }

    private var next: String {
        let s = settings
        switch step {
        case 0: return s.t("Let's go", "Los geht's")
        case 1 where !hasBrain: return s.t("Later", "Später")
        case 2 where !mic && !camera: return s.t("Not now", "Nicht jetzt")
        case last: return s.t("Say hello", "Sag Hallo")
        default: return s.t("Next", "Weiter")
        }
    }

    private var title: String {
        let s = settings
        return [s.t("Hi, I'm \(s.name).", "Hallo, ich bin \(s.name)."), s.t("What do I think with?", "Womit denke ich?"), s.t("May I see and hear you?", "Darf ich dich sehen und hören?"),
                s.t("Who are we?", "Wer sind wir?"), s.t("Make me feel at home", "Mach es mir gemütlich"), s.t("All set!", "Fertig!")][step]
    }

    private var text: String {
        let s = settings
        return [
            s.t("I'm a little companion for your desk. I look out for you, chat when you like, and keep you company. This takes about a minute.", "Ich bin ein kleiner Begleiter für deinen Schreibtisch. Ich achte auf dich, plaudere, wenn du magst, und leiste dir Gesellschaft. Das hier dauert etwa eine Minute."),
            s.t("Gemini, Claude, ChatGPT, NVIDIA, Ollama or your own NOVA server.", "Mit Gemini, Claude, ChatGPT, NVIDIA, Ollama oder deinem eigenen NOVA-Server."),
            s.t("I need the microphone to talk with you. With the camera my eyes follow you; that happens on this iPhone only.", "Das Mikrofon brauche ich, um mit dir zu sprechen. Mit der Kamera folgen dir meine Augen; das passiert nur auf diesem iPhone."),
            s.t("You can change all of this later.", "Das kannst du alles später ändern."),
            s.t("I work best sideways, on a charger, always on.", "Am besten stehe ich quer am Ladegerät und bin immer an."),
            s.t("Tap my eyes to talk. Double tap to put me to sleep. Press and hold for settings.", "Tippe auf meine Augen, um zu sprechen. Doppelt tippen schickt mich schlafen. Gedrückt halten öffnet die Einstellungen.")
        ][step]
    }

    @ViewBuilder private var content: some View {
        let s = settings
        switch step {
        case 0:
            Section { Picker(s.t("Language", "Sprache"), selection: $settings.language) { Text("Deutsch").tag("de"); Text("English").tag("en"); Text(s.t("Whatever I speak", "Die, die ich spreche")).tag("auto") }.listRowBackground(Theme.panel) }
        case 1:
            AIChoice(companion: companion, settings: settings, asksPermission: false)
        case 2:
            Section {
                permission(s.t("Microphone", "Mikrofon"), "mic.fill", mic) { mic = await companion.askMic(); return mic }
                if !s.providerKind.isLive {   // it reads words, so this iPhone turns your voice into text
                    permission(s.t("Speech recognition", "Spracherkennung"), "text.bubble.fill", speech) { speech = await SpeechEar.askPermission(); companion.applySettings(); return speech }
                }
                permission(s.t("Camera", "Kamera"), "camera.fill", camera) { camera = await companion.askCamera(); return camera }
                if mic { Choice(s.t("Listen for “Orbit” and “Orby”", "Auf „Orbit“ und „Orby“ hören"), s.t("Recognised on this iPhone. The orange dot stays on.", "Wird auf diesem iPhone erkannt. Der orange Punkt bleibt an."), $settings.wakeWordOn) }
            }
        case 3:
            Section {
                Field(title: s.t("What should I call you?", "Wie soll ich dich nennen?"), about: s.t("Leave it empty and I'll ask.", "Leer lassen, dann frage ich."), prompt: s.t("Your name", "Dein Name"), text: $settings.userName)
                Field(title: s.t("My name", "Mein Name"), text: $settings.companionName)
            }
            if s.providerKind == .gemini && !s.geminiKey.isEmpty { GeminiVoices(companion: companion, settings: settings) }
        case 4: Section { Appliance(companion: companion, settings: settings) }
        default:
            if !hasBrain { Section { Note(s.t("I can't talk yet: set up an AI any time under Settings → Conversation.", "Noch kann ich nicht sprechen: Eine KI kannst du jederzeit unter Einstellungen → Gespräch einrichten."), Theme.warn) } }
        }
    }

    private func permission(_ title: String, _ icon: String, _ allowed: Bool, ask: @escaping () async -> Bool) -> some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(Theme.ink)
            Spacer()
            if allowed { Label(settings.t("Allowed", "Erlaubt"), systemImage: "checkmark").foregroundStyle(Theme.good) }
            else { Button(settings.t("Allow", "Erlauben")) { Task { if await !ask() { openSystemSettings() } } }.buttonStyle(.bordered) }
        }
        .listRowBackground(Theme.panel)
    }
}
