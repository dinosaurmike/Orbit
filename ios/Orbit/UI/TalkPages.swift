import AVFoundation
import SwiftUI

/// Which AI it talks through, its voice, and how a conversation goes.
struct TalkPage: View {
    let companion: Companion
    @Bindable var settings: Settings

    var body: some View {
        let s = settings
        AIChoice(companion: companion, settings: settings)
        if s.providerKind.isLive { GeminiVoices(companion: companion, settings: settings) }
        Section(s.t("Its name", "Sein Name")) {
            Choice(s.t("Listen for its name", "Auf seinen Namen hören"),
                   s.t("Say “Orbit” or “Orby”. Recognised on this iPhone only. The orange microphone dot stays on.", "Sag „Orbit“ oder „Orby“. Wird nur auf diesem iPhone erkannt. Der orange Mikrofonpunkt bleibt an."),
                   Binding { s.wakeWordOn } set: { on in
                       if on { Task { if await companion.askMic() { s.wakeWordOn = true; companion.applySettings() } } } else { s.wakeWordOn = false; companion.applySettings() }
                   })
            if s.wakeWordOn {
                Choice(s.t("Fast ear", "Schnelles Ohr"), s.t("A small network trained for “Orbit” and “Orby”. Switch off to choose your own words.", "Ein kleines Netz, trainiert auf „Orbit“ und „Orby“. Ausschalten, um eigene Wörter zu wählen."),
                       Binding { s.fastWake } set: { on in
                           s.fastWake = on
                           if on { companion.applySettings() } else { Task { _ = await SpeechEar.askPermission(); companion.applySettings() } }
                       })
                if s.fastWake { Training(companion: companion, settings: settings) } else {
                    Field(title: s.t("Wake words", "Weckwörter"), about: s.t("Separate with commas. Uses Apple's speech recognition on this iPhone.", "Mit Komma trennen. Nutzt Apples Spracherkennung auf diesem iPhone."), text: $settings.wakePhrase)
                }
                Choice(s.t("Answer “Yes?”", "Mit „Ja?“ antworten"), s.t("If you pause after its name (with a Gemini voice).", "Wenn du nach seinem Namen kurz wartest (mit Gemini-Stimme)."), $settings.wakeReply)
            }
        }
        Section(s.t("In a conversation", "Im Gespräch")) {
            Picker(s.t("Language", "Sprache"), selection: $settings.language) {
                Text("Deutsch").tag("de"); Text("English").tag("en"); Text(s.t("Whatever I speak", "Die, die ich spreche")).tag("auto")
            }
            .listRowBackground(Theme.panel)
            Choice(s.t("Let me interrupt", "Unterbrechen erlauben"), s.t("Just talk over it and it stops.", "Sprich einfach dazwischen, dann hört es auf."), $settings.allowInterrupt)
            Choice(s.t("Captions", "Untertitel"), "", $settings.captions)
            if companion.textAI?.searches ?? true { Choice(s.t("Web search", "Websuche"), "", $settings.webSearch) }
            if s.providerKind.isLive {
                Choice(s.t("Natural conversation", "Natürliches Gespräch"), s.t("Suits its tone to yours and stays quiet when you talk to someone else.", "Passt den Ton an deinen an und bleibt still, wenn du mit jemand anderem sprichst."), $settings.naturalTalk)
                Choice(s.t("Connect early", "Früh verbinden"), s.t("Gets the connection ready when you start speaking to it. Nothing you say is sent until the conversation begins.", "Bereitet die Verbindung vor, sobald du es ansprichst. Gesagtes wird erst gesendet, wenn das Gespräch beginnt."), $settings.connectEarly)
            }
            Amount(s.t("End after quiet", "Ende nach Stille"), "", "\(Int(s.quietTimeout)) s", $settings.quietTimeout, 10...120, step: 5)
            Amount(s.t("Its volume", "Seine Lautstärke"), "", "\(Int(s.voiceVolume * 100)) %", $settings.voiceVolume, 0.2...1)
            VoiceLevel(companion: companion, settings: settings)
        }
    }
}

/// The key, where to get one, and whether it works. Also used in the first-time setup.
struct KeyField: View {
    @Bindable var settings: Settings
    var body: some View {
        let s = settings
        Field(title: s.t("API key", "API-Schlüssel"), about: s.t("Kept in this iPhone's Keychain.", "Liegt im Schlüsselbund dieses iPhones."), prompt: s.t("Paste it here", "Hier einfügen"), secret: true, text: $settings.geminiKey)
        Link(s.t("Get a free key from Google", "Kostenlosen Schlüssel bei Google holen"), destination: URL(string: "https://aistudio.google.com/apikey")!).listRowBackground(Theme.panel)
        if !s.geminiKey.isEmpty {
            TryButton(s.t("Test the key", "Schlüssel testen")) {
                if let why = await GeminiText.test(key: s.geminiKey) { throw OrbitError(why) }
                return s.t("The key works", "Der Schlüssel funktioniert")
            }
        }
    }
}

struct GeminiVoices: View {
    let companion: Companion
    @Bindable var settings: Settings
    var body: some View {
        let s = settings
        Section(s.t("Voice", "Stimme")) {
            Note(s.t("Tap one to hear it and choose it.", "Antippen, um sie zu hören und zu wählen."))
            ForEach(Voices.gemini) { voice in
                Button {
                    s.voice = voice.name
                    companion.voices.sample(voice.name)
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(voice.name).foregroundStyle(Theme.ink)
                            Text("\(voice.sound) · \(voice.kind)").font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if companion.voices.loading == voice.name { ProgressView() }
                        else if s.voice == voice.name { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(s.voice == voice.name ? .isSelected : [])
                .listRowBackground(Theme.panel)
            }
            if !companion.voices.problem.isEmpty { Note(companion.voices.problem, Theme.warn) }
        }
    }
}

struct NovaSetup: View {
    let companion: Companion
    @Bindable var settings: Settings
    var body: some View {
        let s = settings
        Section(s.t("Your NOVA server (Hermes)", "Dein NOVA-Server (Hermes)")) {
            Field(title: s.t("Address", "Adresse"), about: s.t("https:// outside your own network. A profile address (…/p/name) works too.", "https:// außerhalb deines Netzes. Eine Profiladresse (…/p/name) geht auch."), prompt: "https://hermes.example.com", text: $settings.novaAddress)
            Field(title: s.t("API key", "API-Schlüssel"), about: "API_SERVER_KEY", secret: true, text: $settings.novaToken)
            DisclosureGroup("Cloudflare Access") {
                Field(title: "Client ID", secret: true, text: $settings.novaAccessId)
                Field(title: "Client Secret", secret: true, text: $settings.novaAccessSecret)
            }
            .listRowBackground(Theme.panel)
            TryButton(s.t("Test the connection", "Verbindung testen")) {
                _ = try await companion.nova.test()
                return s.t("Connected to Hermes", "Mit Hermes verbunden")
            }
            Field(title: s.t("What it calls itself", "Wie es sich nennt"), text: $settings.novaName)
            Choice(s.t("Daily briefing", "Tägliches Briefing"), s.t("With the first hello of the day, from your own services.", "Mit der ersten Begrüßung des Tages, aus deinen eigenen Diensten."), $settings.novaBriefing)
        }
    }
}

/// Shows the microphone live, so you can set how loud counts as talking.
private struct VoiceLevel: View {
    let companion: Companion
    @Bindable var settings: Settings
    var body: some View {
        let s = settings
        VStack(alignment: .leading, spacing: 6) {
            Choice(s.t("Try the microphone", "Mikrofon ausprobieren"), "", Binding { companion.testingMic } set: { on in
                if on { Task { if await companion.askMic() { companion.testingMic = true } else { openSystemSettings() } } } else { companion.testingMic = false }
            })
            if companion.testingMic {
                TimelineView(.periodic(from: .now, by: 0.05)) { _ in
                    GeometryReader { geo in
                        let level = companion.audio.mic.level
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.backdrop)
                            Capsule().fill(level > s.voiceThreshold ? Theme.good : Theme.accent).frame(width: max(8, geo.size.width * level))
                            Rectangle().fill(Theme.ink).frame(width: 2).offset(x: geo.size.width * s.voiceThreshold)
                        }
                    }
                }
                .frame(height: 12)
                .accessibilityLabel(s.t("Microphone level", "Mikrofonpegel"))
            }
        }
        .listRowBackground(Theme.panel)
        Amount(s.t("What counts as talking", "Was als Sprechen zählt"), s.t("Higher if noises in the room set it off.", "Höher, wenn Geräusche im Raum es auslösen."), "\(Int(s.voiceThreshold * 100))", $settings.voiceThreshold, 0.02...0.5)
    }
}

private struct Training: View {
    let companion: Companion
    @Bindable var settings: Settings
    @State private var problem = ""
    var body: some View {
        let s = settings
        VStack(alignment: .leading, spacing: 8) {
            if let t = companion.training {
                if t.done {
                    let before = t.scores.count { $0 >= VoiceTraining.standard }, after = t.scores.count { $0 >= t.threshold }
                    Text(s.t("It would have caught \(before) of 10 before, now \(after) of 10.", "Vorher hätte es \(before) von 10 erkannt, jetzt \(after) von 10.")).foregroundStyle(Theme.ink)
                    HStack {
                        Button(s.t("Use this", "Übernehmen")) { companion.endTraining(keep: true) }.buttonStyle(.borderedProminent)
                        Button(s.t("Discard", "Verwerfen")) { companion.endTraining(keep: false) }.buttonStyle(.borderless)
                    }
                } else {
                    Text(t.ready ? s.t("Say its name, then pause: \(t.scores.count) of 10", "Sag seinen Namen, dann kurz Pause: \(t.scores.count) von 10") : s.t("Getting ready…", "Macht sich bereit …")).foregroundStyle(Theme.ink)
                    ProgressView(value: Double(t.scores.count), total: 10)
                    Button(s.t("Stop", "Abbrechen")) { companion.endTraining(keep: false) }.buttonStyle(.borderless)
                }
            } else {
                Button(s.t("Teach it your voice", "Deine Stimme beibringen")) {
                    do { try companion.startTraining(); problem = "" } catch { problem = error.localizedDescription }
                }
                .buttonStyle(.borderless)
                Text(problem.isEmpty ? s.t("Say its name ten times. Only a number is kept, no recording. Sensitivity now: \(Int((1 - s.earThreshold) * 100)) %", "Sag zehnmal seinen Namen. Gespeichert wird nur eine Zahl, keine Aufnahme. Empfindlichkeit jetzt: \(Int((1 - s.earThreshold) * 100)) %") : problem)
                    .font(.footnote).foregroundStyle(problem.isEmpty ? Theme.muted : Theme.bad)
            }
        }
        .listRowBackground(Theme.panel)
    }
}

/// Who it is.
struct CharacterPage: View {
    let companion: Companion
    @Bindable var settings: Settings
    var body: some View {
        let s = settings
        Section(s.t("Who's who", "Wer ist wer")) {
            Field(title: s.t("Its name", "Sein Name"), text: $settings.companionName)
            Field(title: s.t("Your name", "Dein Name"), prompt: s.t("Not set", "Nicht angegeben"), text: $settings.userName)
            Field(title: s.t("Your birthday", "Dein Geburtstag"), about: s.t("Month-day, for example 07-21.", "Monat-Tag, zum Beispiel 07-21."), prompt: s.t("MM-DD", "MM-TT"), text: $settings.birthday)
        }
        Section(s.t("Personality", "Persönlichkeit")) {
            Picker(s.t("Kind", "Art"), selection: $settings.personality) {
                ForEach(Personality.all, id: \.text) { Text($0.name).tag($0.text) }
                if !Personality.all.contains(where: { $0.text == s.personality }) { Text(s.t("My own", "Eigene")).tag(s.personality) }
            }
            .listRowBackground(Theme.panel)
            VStack(alignment: .leading) {
                Text(s.t("In words", "In Worten")).foregroundStyle(Theme.ink)
                TextField("", text: $settings.personality, axis: .vertical).lineLimit(3...8).font(.callout).accessibilityLabel(s.t("Personality in words", "Persönlichkeit in Worten"))
            }
            .listRowBackground(Theme.panel)
        }
        Section(s.t("How alive it is", "Wie lebendig es ist")) {
            Amount(s.t("Liveliness", "Lebendigkeit"), s.t("How much it does by itself.", "Wie viel es von sich aus tut."), "\(Int(s.liveliness * 100)) %", $settings.liveliness, 0...1)
            Choice(s.t("Shows feelings while talking", "Zeigt Gefühle beim Sprechen"), "", $settings.expressions)
            Choice(s.t("Little habits", "Kleine Eigenheiten"), s.t("Yawns, sneezes, fireflies.", "Gähnen, Niesen, Glühwürmchen."), $settings.habits)
            Choice(s.t("Smiles back", "Lächelt zurück"), "", $settings.smileBack)
            Choice(s.t("Likes being petted", "Mag Streicheln"), "", $settings.petting)
            Choice(s.t("Sounds", "Geräusche"), "", $settings.soundsOn)
            if s.soundsOn { Amount(s.t("Sound volume", "Lautstärke der Geräusche"), "", "\(Int(s.soundVolume * 100)) %", $settings.soundVolume, 0.1...1) }
        }
        Section(s.t("A life of its own", "Ein eigenes Leben")) {
            Choice(s.t("Has a hobby", "Hat ein Hobby"), s.t("Once a day it learns something about it and writes a journal entry (one small AI request).", "Einmal am Tag lernt es etwas darüber und schreibt ins Tagebuch (eine kleine KI-Anfrage)."), $settings.innerLifeOn)
            if s.innerLifeOn {
                Field(title: "Hobby", about: s.t("Leave empty and it picks one.", "Leer lassen, dann sucht es sich eins aus."), prompt: s.t("Its own choice", "Selbst gewählt"), text: $settings.hobby)
                Button(s.t("Do homework now", "Jetzt Hausaufgaben machen")) { companion.life.doHomework() }.disabled(companion.life.working).listRowBackground(Theme.panel)
                if !companion.life.status.isEmpty { Note(companion.life.status) }
                let _ = companion.memory.version
                ForEach(companion.memory.lines(.journal).suffix(3).reversed()) { Note(MemoryStore.dated($0)) }
            }
        }
        if let days = s.daysKnown() { Section { Note(s.t("You met on \(s.firstMet), \(days) days ago.", "Ihr kennt euch seit dem \(s.firstMet), also \(days) Tagen.")) } }
    }
}

struct EyesPage: View {
    let companion: Companion
    @Bindable var settings: Settings
    @State private var code = ""
    @State private var bad = false
    var body: some View {
        let s = settings
        Section {
            EyePreview(companion: companion).frame(height: 150).listRowInsets(EdgeInsets()).listRowBackground(Color.black)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(EyeLook.presets, id: \.self) { name in
                        Button(name) { s.eyeLook = .preset(name) }.buttonStyle(.bordered).tint(s.eyeLook == .preset(name) ? Theme.accent : Theme.muted)
                    }
                }
            }
            .listRowBackground(Theme.panel)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(["happy", "love", "wink", "surprised", "sad", "yawn", "sneeze", "firefly", "glitch", "dizzy", "boing"].filter { Moves.all[$0] != nil }, id: \.self) { move in
                        Button(move.replacingOccurrences(of: "_", with: " ")) { companion.show(move) }.buttonStyle(.bordered).tint(Theme.muted)
                    }
                }
            }
            .listRowBackground(Theme.panel)
        }
        Section(s.t("Fine-tune", "Feinabstimmung")) {
            Amount(s.t("Size", "Größe"), "", "\(Int(s.eyeSize * 100)) %", $settings.eyeSize, 0.6...1.3)
            Amount(s.t("Ring", "Ring"), "", "\(Int(s.ringThickness * 100)) %", $settings.ringThickness, 0.4...2)
            Choice(s.t("Holographic", "Holografisch"), "", $settings.holographic)
            if s.holographic {
                Amount(s.t("Glow", "Leuchten"), "", "\(Int(s.glow * 100)) %", $settings.glow, 0...3)
                Amount(s.t("Rainbow sheen", "Regenbogenschimmer"), "", "\(Int(s.sheen * 100)) %", $settings.sheen, 0...1.6)
                Choice(s.t("Colour fringes", "Farbsäume"), "", $settings.fringes)
                if s.fringes {
                    Amount(s.t("Fringe size", "Breite der Farbsäume"), "", "\(Int(s.fringeSize * 100)) %", $settings.fringeSize, 0.2...3)
                    Amount(s.t("Fringe speed", "Tempo der Farbsäume"), "", "\(Int(s.fringeSpeed * 100)) %", $settings.fringeSpeed, 0...3)
                }
                Choice(s.t("Trail", "Nachziehen"), "", $settings.trail)
                if s.trail { Amount(s.t("Trail length", "Länge"), "", "\(Int(s.trailLength))", $settings.trailLength, 2...15, step: 1) }
                Choice(s.t("Bright edges", "Helle Kanten"), "", $settings.edges)
                Choice(s.t("Glint", "Lichtreflex"), "", $settings.glint)
            }
            Choice(s.t("Scan lines", "Bildzeilen"), "", $settings.scanLines)
            if s.scanLines {
                Amount(s.t("Lines", "Zeilen"), "", "\(Int(s.scanCount))", $settings.scanCount, 30...400)
                Amount(s.t("Line width", "Zeilenbreite"), "", "\(Int(s.scanThickness * 100)) %", $settings.scanThickness, 0.05...0.9)
            }
            Choice(s.t("Tap hints", "Tipphinweise"), "", $settings.showHints)
        }
        Section(s.t("Share this look", "Diesen Look teilen")) {
            ShareLink(item: s.eyeLook.code) { Label(s.t("Share as text", "Als Text teilen"), systemImage: "square.and.arrow.up") }.listRowBackground(Theme.panel)
            Field(title: s.t("Use a shared look", "Geteilten Look verwenden"), prompt: "ORBIT-EYES:…", text: $code)
            if !code.isEmpty {
                Button(s.t("Apply", "Anwenden")) { if let look = EyeLook(code: code, from: s.eyeLook) { s.eyeLook = look; code = ""; bad = false } else { bad = true } }.listRowBackground(Theme.panel)
                if bad { Note(s.t("That isn't a look from Orbit.", "Das ist kein Look von Orbit."), Theme.bad) }
            }
        }
    }
}
