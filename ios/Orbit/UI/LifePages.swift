import SwiftUI

/// What it may see, know and remember, and how to make it forget.
struct SensesPage: View {
    let companion: Companion
    @Bindable var settings: Settings
    @State private var newName = ""

    private func applied(_ path: ReferenceWritableKeyPath<Settings, Bool>) -> Binding<Bool> {
        Binding { settings[keyPath: path] } set: { settings[keyPath: path] = $0; companion.applySettings() }
    }

    var body: some View {
        let s = settings, memory = companion.memory
        _ = memory.version
        return Group {
            Section(s.t("How much it notices", "Wie viel es wahrnimmt")) {
                Picker(s.t("Preset", "Voreinstellung"), selection: Binding { s.privacyPreset } set: { if let p = $0 { s.apply(p); companion.applySettings() } }) {
                    Text(s.t("Private", "Privat")).tag(PrivacyPreset?.some(.private))
                    Text(s.t("Balanced", "Ausgewogen")).tag(PrivacyPreset?.some(.balanced))
                    Text(s.t("Social", "Gesellig")).tag(PrivacyPreset?.some(.social))
                }
                .pickerStyle(.segmented)
                .listRowBackground(Theme.panel)
                Note(s.t("Faces, gestures and its name are recognised on this iPhone; those pictures never leave it. A photo is sent to your AI only when you ask it to look, or for the daily glance below.",
                         "Gesichter, Gesten und sein Name werden auf diesem iPhone erkannt; diese Bilder verlassen es nie. Ein Foto geht nur an deine KI, wenn du es bittest zu schauen, oder für den täglichen Blick unten."))
            }
            Section(s.t("Camera", "Kamera")) {
                Choice(s.t("Watch for me", "Nach mir schauen"), s.t("The eyes follow you, and it wakes when you come back.", "Die Augen folgen dir, und es wacht auf, wenn du zurückkommst."),
                       Binding { s.cameraOn } set: { on in s.cameraOn = on; if on { Task { _ = await companion.askCamera() } } else { companion.applySettings() } })
                if s.cameraOn {
                    Choice(s.t("Look when I ask", "Schauen, wenn ich darum bitte"), s.t("“What am I holding?” sends one photo.", "„Was halte ich in der Hand?“ sendet ein Foto."), $settings.vision)
                    if s.vision { Choice(s.t("Notice things when I arrive", "Beim Ankommen etwas bemerken"), s.t("One photo a day, with its hello.", "Ein Foto am Tag, mit der Begrüßung."), $settings.noticeThings) }
                    Choice(s.t("Hand gestures", "Handgesten"), s.t("Open hand, 👍, 👎, ✌️, 🤟 and a raised finger for quiet.", "Offene Hand, 👍, 👎, ✌️, 🤟 und ein erhobener Finger für Ruhe."), applied(\.gesturesOn))
                }
            }
            Section(s.t("Faces it knows", "Gesichter, die es kennt")) {
                Choice(s.t("Know who's who", "Wissen, wer wer ist"), s.t("Keeps numbers describing each face on this iPhone, not photos. Ask people before you teach it their face.", "Speichert auf diesem iPhone Zahlen, die jedes Gesicht beschreiben, keine Fotos. Frag die Menschen, bevor du ihm ihr Gesicht beibringst."), applied(\.peopleOn))
                if s.peopleOn {
                    ForEach(memory.people()) { person in
                        HStack {
                            Text(person.name).foregroundStyle(Theme.ink)
                            Spacer()
                            DeleteButton(s.t("Forget", "Vergessen"), s.t("Forget \(person.name)'s face?", "Das Gesicht von \(person.name) vergessen?"), s) { companion.people.forget(person) }.buttonStyle(.borderless)
                        }
                        .listRowBackground(Theme.panel)
                    }
                    Field(title: s.t("Someone new, in front of the camera now", "Jemand Neues, jetzt vor der Kamera"), prompt: s.t("Name", "Name"), text: $newName)
                    if let meeting = companion.people.meeting { Note(s.t("Learning \(meeting)'s face: look at the camera for a moment…", "Lernt das Gesicht von \(meeting): kurz in die Kamera schauen …"), Theme.accent) }
                    else if !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button(s.t("Learn this face", "Dieses Gesicht lernen")) { companion.people.meet(newName.trimmingCharacters(in: .whitespaces)); newName = ""; companion.applySettings() }.listRowBackground(Theme.panel)
                    }
                }
            }
            Section(s.t("What it remembers", "Was es sich merkt")) {
                Choice(s.t("Remember things about me", "Dinge über mich merken"), s.t("Kept on this iPhone, and told to your AI at the start of a conversation.", "Liegt auf diesem iPhone und wird deiner KI zu Beginn eines Gesprächs mitgegeben."), $settings.memoryOn)
                Choice(s.t("Conversation diary", "Gesprächstagebuch"), s.t("One line after each real conversation.", "Eine Zeile nach jedem richtigen Gespräch."), $settings.diaryOn)
                Memories(title: s.t("Notes", "Notizen"), lines: memory.lines(.note), companion: companion)
                Memories(title: s.t("Diary", "Tagebuch"), lines: memory.lines(.diary), companion: companion)
                Memories(title: s.t("Moments", "Momente"), lines: memory.lines(.moment), companion: companion)
                let waiting = memory.messages()
                if !waiting.isEmpty {
                    DisclosureGroup(s.t("Messages waiting (\(waiting.count))", "Wartende Nachrichten (\(waiting.count))")) {
                        ForEach(waiting) { Note(s.t("For \($0.to), from \($0.from): \($0.text)", "Für \($0.to), von \($0.from): \($0.text)")) }
                    }
                    .listRowBackground(Theme.panel)
                }
            }
            Section(s.t("Recent conversations", "Letzte Gespräche")) {
                Choice(s.t("Keep a detailed log", "Ausführliches Protokoll"), s.t("The last ten, on this iPhone only.", "Die letzten zehn, nur auf diesem iPhone."), $settings.convoLogOn)
                let talks = memory.talks()
                ForEach(talks, id: \.first?.talk) { lines in
                    DisclosureGroup(lines[0].at.formatted(date: .abbreviated, time: .shortened)) {
                        Note(Self.text(lines))
                    }
                    .listRowBackground(Theme.panel)
                }
                if !talks.isEmpty { DeleteButton(s.t("Delete the log", "Protokoll löschen"), s.t("Delete all \(talks.count) logged conversations?", "Alle \(talks.count) protokollierten Gespräche löschen?"), s) { memory.clearTalks() } }
            }
            Section {
                DeleteButton(s.t("Forget everything", "Alles vergessen"),
                             s.t("Notes, diary, moments, journal, faces, messages, reminders, music history and conversation logs are deleted for good. Settings and keys stay.",
                                 "Notizen, Tagebuch, Momente, Journal, Gesichter, Nachrichten, Erinnerungen, Musikverlauf und Gesprächsprotokolle werden endgültig gelöscht. Einstellungen und Schlüssel bleiben."), s) { companion.forgetEverything() }
            }
        }
    }

    static func text(_ lines: [TalkLine]) -> String {
        lines.map { line in
            let who = switch TalkLine.Kind(rawValue: line.kind) { case .heard: "→ "; case .said: "← "; case .tool: "⚙︎ "; case .photo: "📷 "; default: "· " }
            return who + line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }.joined(separator: "\n")
    }
}

/// A list of remembered lines; swipe one away to delete it.
private struct Memories: View {
    let title: String
    let lines: [MemoryLine]
    let companion: Companion
    var body: some View {
        if !lines.isEmpty {
            DisclosureGroup("\(title) (\(lines.count))") {
                ForEach(lines.reversed()) { line in
                    HStack {
                        Text(MemoryStore.dated(line)).font(.footnote).foregroundStyle(Theme.ink)
                        Spacer()
                        Button(role: .destructive) { companion.memory.remove(line) } label: { Image(systemName: "trash").frame(minWidth: 44, minHeight: 32) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(companion.settings.t("Delete", "Löschen"))
                    }
                }
            }
            .listRowBackground(Theme.panel)
        }
    }
}

struct DayPage: View {
    let companion: Companion
    @Bindable var settings: Settings
    @State private var town = ""

    var body: some View {
        let s = settings, memory = companion.memory
        Section(s.t("Company", "Gesellschaft")) {
            Choice(s.t("Say hello when I arrive", "Begrüßen, wenn ich komme"), "", $settings.greet)
            if s.greet { Amount(s.t("After I've been away", "Nachdem ich weg war"), "", s.t("\(Int(s.greetAfter)) min", "\(Int(s.greetAfter)) Min."), $settings.greetAfter, 1...120, step: 1) }
            Choice(s.t("Gentle nudges", "Sanfte Anstöße"), s.t("A stretch after two hours, and bed after eleven.", "Dehnen nach zwei Stunden und Schlafengehen nach elf."), $settings.nudges)
        }
        Section(s.t("Reminders and timers", "Erinnerungen und Timer")) {
            if memory.reminders.isEmpty { Note(s.t("None set. Say “remind me at three to…”, “timer for ten minutes” or “focus for 25 minutes”.", "Keine gesetzt. Sag „erinnere mich um drei an …“, „Timer auf zehn Minuten“ oder „Fokus für 25 Minuten“.")) }
            ForEach(memory.reminders) { r in
                HStack {
                    VStack(alignment: .leading) {
                        Text(r.what).foregroundStyle(Theme.ink)
                        Text(r.at.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button(s.t("Delete", "Löschen"), role: .destructive) {
                        let at = r.at, what = r.what
                        if what == Prompts.focusLabel { companion.stopFocus() } else { memory.removeReminders { $0.at == at && $0.what == what } }
                    }
                    .buttonStyle(.borderless)
                }
                .listRowBackground(Theme.panel)
            }
            Button(s.focusing() ? s.t("End the focus session", "Fokus beenden") : s.t("Focus for 25 minutes", "25 Minuten Fokus")) {
                if s.focusing() { companion.stopFocus() } else { companion.startFocus(minutes: 25) }
            }
            .listRowBackground(Theme.panel)
        }
        Section(s.t("Weather", "Wetter")) {
            Field(title: s.t("Town", "Ort"), about: s.weatherTown.isEmpty ? s.t("Only the town's name is sent (Open-Meteo), never your location.", "Gesendet wird nur der Ortsname (Open-Meteo), nie dein Standort.") : s.t("Now: \(s.weatherTown)", "Jetzt: \(s.weatherTown)"), prompt: s.t("e.g. Berlin", "z. B. Berlin"), text: $town)
            if !town.trimmingCharacters(in: .whitespaces).isEmpty {
                TryButton(s.t("Save the town", "Ort speichern")) {
                    let before = s.weatherSpot
                    s.weatherSpot = ""
                    let answer = await companion.weather.setTown(town)
                    if s.weatherSpot.isEmpty { s.weatherSpot = before; throw OrbitError(answer) }
                    town = ""
                    companion.weather.show()
                    return s.weatherTown
                }
            }
            if !s.weatherTown.isEmpty {
                Choice(s.t("In the eyes each morning", "Morgens in den Augen"), "", $settings.weatherOn)
                Choice(s.t("In the first hello", "In der ersten Begrüßung"), "", $settings.weatherHello)
            }
            Picker(s.t("Degrees", "Grad"), selection: $settings.tempUnit) { Text("°C").tag("C"); Text("°F").tag("F") }.listRowBackground(Theme.panel)
        }
        Section(s.t("Calendar", "Kalender")) {
            Choice(s.t("Know my day", "Meinen Tag kennen"), s.t("Reads today's events: a rundown in the morning, a reminder ten minutes before. They're told to your AI in a conversation.", "Liest die heutigen Termine: morgens ein Überblick, zehn Minuten vorher eine Erinnerung. Im Gespräch gehen sie an deine KI."),
                   Binding { s.calendarOn } set: { on in
                       if !on { s.calendarOn = false } else { Task { if await companion.calendar.askPermission() { s.calendarOn = true } else { openSystemSettings() } } }
                   })
        }
        Section(s.t("Music", "Musik")) {
            Choice(s.t("Play and control music", "Musik abspielen und steuern"), s.t("Radio, calm sounds, and your Apple Music library. iOS doesn't let apps control Spotify or other players.", "Radio, ruhige Klänge und deine Apple-Music-Mediathek. Spotify und andere Player darf eine App unter iOS nicht steuern."), $settings.musicOn)
            if s.musicOn {
                if !MusicControl.allowed { Button(s.t("Allow the music library", "Musikmediathek erlauben")) { Task { if await !companion.player.askPermission() { openSystemSettings() } } }.listRowBackground(Theme.panel) }
                HStack {
                    Button(s.t("Rain", "Regen")) { _ = companion.player.playSounds("rain") }
                    Button(s.t("Calm radio", "Ruhiges Radio")) { Task { _ = await companion.player.playRadio("ambient") } }
                    Button(s.t("Stop", "Stopp")) { companion.player.pauseNow() }
                }
                .buttonStyle(.bordered)
                .listRowBackground(Theme.panel)
                Amount(s.t("Radio and sounds", "Radio und Klänge"), "", "\(Int(s.soundscapeVolume * 100)) %", $settings.soundscapeVolume, 0.05...1)
                Choice(s.t("Quieter while we talk", "Leiser, während wir reden"), "", $settings.musicDuck)
                Choice(s.t("Gestures for music", "Gesten für Musik"), s.t("Stroke to skip, open hand to pause, 👍 to like.", "Streichen für weiter, offene Hand für Pause, 👍 für gefällt mir."), $settings.musicGestures)
                Choice(s.t("Moves to the beat", "Bewegt sich im Takt"), s.t("Uses the microphone only while it's on anyway.", "Nutzt das Mikrofon nur, wenn es ohnehin an ist."), $settings.musicDance)
                Choice(s.t("Album colours in the eyes", "Albumfarben in den Augen"), "", $settings.musicColors)
                Choice(s.t("Show the song's name", "Titel anzeigen"), "", $settings.musicTitle)
                Choice(s.t("Remember what I play", "Merken, was ich höre"), "", $settings.musicMemory)
            }
        }
    }
}

/// Orbit Desk, coding agents, the webhook, screen looks and other Orbits.
struct AgentsPage: View {
    let companion: Companion
    @Bindable var settings: Settings
    @State private var code = ""
    @State private var found: [DeskLink.Found] = []

    var body: some View {
        let s = settings, desk = companion.desk
        Section(s.t("News from coding agents", "Nachrichten von Coding-Agenten")) {
            Choice(s.t("Tell me about them", "Mir davon erzählen"), s.t("Claude Code, Codex, Cursor, Hermes and your scripts: done, failed, tests, builds, or waiting for you.", "Claude Code, Codex, Cursor, Hermes und deine Skripte: fertig, fehlgeschlagen, Tests, Builds oder wartet auf dich."),
                   Binding { s.agentsOn } set: { s.agentsOn = $0; companion.applySettings() })
            if s.agentsOn { Choice(s.t("Say it out loud", "Laut sagen"), s.t("Otherwise only the eyes and a sound.", "Sonst nur mit Augen und Ton."), $settings.agentSpeak) }
            ForEach(companion.news.waiting) { Note("\($0.source): \($0.text)") }
        }
        Section("Orbit Desk") {
            if desk.paired {
                Note(desk.news.isEmpty ? s.t("Paired with \(s.deskName)", "Gekoppelt mit \(s.deskName)") : desk.news, desk.connected ? Theme.good : Theme.warn)
                Choice(s.t("May look at the screen", "Darf den Bildschirm sehen"), s.t("Only when you ask.", "Nur, wenn du darum bittest."), $settings.deskScreen)
                TryButton(s.t("Test the connection", "Verbindung testen")) { try await desk.test() }
                DeleteButton(s.t("Unpair", "Entkoppeln"), s.t("Unpair from \(s.deskName)?", "Von \(s.deskName) entkoppeln?"), s) { desk.unpair() }
            } else {
                Note(s.t("Start Orbit Desk on your Mac or PC (the “desk” folder of the project), on the same Wi-Fi.", "Starte Orbit Desk auf deinem Mac oder PC (Ordner „desk“ im Projekt), im selben WLAN."))
                TryButton(s.t("Find the computer", "Computer suchen")) {
                    found = try await desk.find()
                    guard let first = found.first else { throw OrbitError(s.t("Nothing found. Is Orbit Desk running, and is Orbit allowed on the local network?", "Nichts gefunden. Läuft Orbit Desk, und darf Orbit ins lokale Netzwerk?")) }
                    s.deskAddress = first.address
                    return found.map(\.name).joined(separator: ", ")
                }
                ForEach(found) { item in Button("\(item.name) (\(item.address))") { s.deskAddress = item.address }.listRowBackground(Theme.panel) }
                Field(title: s.t("Address", "Adresse"), prompt: "192.168.…", keyboard: .numbersAndPunctuation, text: $settings.deskAddress)
                Field(title: s.t("Pairing code", "Kopplungscode"), about: s.t("The six digits Orbit Desk shows.", "Die sechs Ziffern, die Orbit Desk zeigt."), prompt: "000000", keyboard: .numbersAndPunctuation, text: $code)
                if code.count == 6 { TryButton(s.t("Pair", "Koppeln")) { s.deskOn = true; let name = try await desk.pair(code: code); code = ""; return s.t("Paired with \(name)", "Gekoppelt mit \(name)") } }
            }
        }
        Section(s.t("Webhook for scripts", "Webhook für Skripte")) {
            Choice(s.t("Take news over the Wi-Fi", "Nachrichten über das WLAN annehmen"), s.t("Scripts, builds and Hermes can post directly to this iPhone while Orbit is open. Needs the token below; not encrypted, so only in a network you trust.", "Skripte, Builds und Hermes können direkt an dieses iPhone senden, solange Orbit offen ist. Braucht das Token unten; unverschlüsselt, also nur in einem Netz, dem du vertraust."),
                   Binding { s.webhookOn } set: { s.webhookOn = $0; companion.applySettings() })
            if s.webhookOn {
                Note(companion.webhook.running ? "POST \(companion.webhook.address ?? s.t("(no Wi-Fi)", "(kein WLAN)"))" : companion.webhook.status, companion.webhook.running ? Theme.ink : Theme.warn)
                ShareLink(item: example) { Label(s.t("Share the command with its token", "Befehl mit Token teilen"), systemImage: "square.and.arrow.up") }.listRowBackground(Theme.panel)
                DeleteButton(s.t("Make a new token", "Neues Token erzeugen"), s.t("Scripts with the old token stop working.", "Skripte mit dem alten Token funktionieren dann nicht mehr."), s) { s.webhookToken = Webhook.newToken() }
            }
        }
        Section(s.t("Seeing your screen", "Deinen Bildschirm sehen")) {
            Choice(s.t("Look at my screen when I ask", "Auf Wunsch auf meinen Bildschirm schauen"), s.t("Through Orbit Desk, or by turning its head to it.", "Über Orbit Desk oder indem es den Kopf dorthin dreht."), $settings.screenLookOn)
            if s.screenLookOn && s.neckOn {
                Choice(s.t("With the back camera", "Mit der Rückkamera"), s.t("When it stands with its back to the screen.", "Wenn es mit dem Rücken zum Bildschirm steht."), $settings.screenBackCamera)
                Button(s.t("Find my screen", "Meinen Bildschirm suchen")) { companion.closeSettings(); companion.findScreen() }.disabled(!companion.neckLink.connected).listRowBackground(Theme.panel)
            }
            Choice(s.t("The computer is on Orbit's left", "Der Computer steht links von Orbit"), "", $settings.deskOnLeft)
        }
        Section(s.t("Other Orbits", "Andere Orbits")) {
            Choice(s.t("Talk to Orbits nearby", "Mit Orbits in der Nähe reden"), s.t("Finds Orbits on the same Wi-Fi for a short chat, Android ones too.", "Findet Orbits im selben WLAN für einen kurzen Plausch, auch Android-Geräte."), Binding { s.peersOn } set: { s.peersOn = $0; companion.applySettings() })
            if s.peersOn {
                let labels = Peers.labels(companion.peers.nearby, own: s.name)
                ForEach(companion.peers.nearby) { peer in
                    Button(labels[peer.id] ?? peer.id) { _ = companion.peers.chat(with: peer.id) }.listRowBackground(Theme.panel)
                }
                Note(companion.peers.status.isEmpty ? s.t("Looking…", "Sucht …") : companion.peers.status)
            }
        }
    }

    private var example: String {
        "curl -s \(companion.webhook.address ?? "http://<iPhone>:\(Webhook.port)/notify") -H 'Authorization: Bearer \(settings.webhookToken)' -H 'Content-Type: application/json' -d '{\"kind\":\"done\",\"source\":\"script\",\"message\":\"Backup finished\"}'"
    }
}
