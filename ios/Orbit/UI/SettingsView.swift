import Network
import SwiftUI

/// Settings: pages on the left, the chosen one on the right. Made for a phone lying sideways on a desk.
struct SettingsView: View {
    @Bindable var companion: Companion
    @State private var page = Page.overview

    enum Page: String, CaseIterable, Identifiable {
        case overview, talk, character, eyes, senses, day, agents, neck, device
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .overview: "checklist"
            case .talk: "waveform"
            case .character: "face.smiling"
            case .eyes: "eyes"
            case .senses: "hand.raised"
            case .day: "sun.max"
            case .agents: "terminal"
            case .neck: "move.3d"
            case .device: "iphone.landscape"
            }
        }
        func title(_ s: Settings) -> String {
            switch self {
            case .overview: s.t("Status", "Status")
            case .talk: s.t("Conversation", "Gespräch")
            case .character: s.t("Character", "Charakter")
            case .eyes: s.t("Eyes", "Augen")
            case .senses: s.t("Privacy", "Privatsphäre")
            case .day: s.t("Day and music", "Alltag und Musik")
            case .agents: s.t("Computer", "Computer")
            case .neck: s.t("Neck", "Neck")
            case .device: s.t("Device", "Gerät")
            }
        }
    }

    var body: some View {
        let s = companion.settings
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button { companion.closeSettings() } label: {
                    Label(s.t("Back to \(s.name)", "Zurück zu \(s.name)"), systemImage: "chevron.backward").font(.headline).frame(minHeight: 44)
                }
                .padding(.leading, 12)
                .padding(.top, 10)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Page.allCases) { item in
                            Button { page = item } label: {
                                Label(item.title(s), systemImage: item.icon)
                                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .foregroundStyle(page == item ? Theme.accent : Theme.ink)
                                    .background(page == item ? Theme.panel : .clear, in: .rect(cornerRadius: 10))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(page == item ? .isSelected : [])
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
            .frame(width: 210)
            Form { content }
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .id(page)
        }
        .background(Theme.backdrop.ignoresSafeArea())
        .tint(Theme.accent)
        .onChange(of: page) { companion.leftPage() }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .overview: OverviewPage(companion: companion) { page = $0 }
        case .talk: TalkPage(companion: companion, settings: companion.settings)
        case .character: CharacterPage(companion: companion, settings: companion.settings)
        case .eyes: EyesPage(companion: companion, settings: companion.settings)
        case .senses: SensesPage(companion: companion, settings: companion.settings)
        case .day: DayPage(companion: companion, settings: companion.settings)
        case .agents: AgentsPage(companion: companion, settings: companion.settings)
        case .neck: NeckPage(companion: companion, settings: companion.settings)
        case .device: DevicePage(companion: companion, settings: companion.settings)
        }
    }
}

/// What works and what doesn't, live, with the way to fix it.
struct OverviewPage: View {
    let companion: Companion
    let go: (SettingsView.Page) -> Void
    @State private var online = true

    private struct Check: Identifiable {
        var id: String
        var state: Int            // 1 fine, 0 switched off, -1 needs attention
        var text: String
        var button = ""
        var fix: () -> Void = {}
    }

    private var checks: [Check] {
        let s = companion.settings
        let change = s.t("Change", "Ändern"), open = s.t("Open", "Öffnen"), allow = s.t("Allow", "Erlauben")
        var list: [Check] = []
        func add(_ id: String, _ state: Int, _ text: String, _ button: String = "", _ fix: @escaping () -> Void = {}) {
            list.append(Check(id: id, state: state, text: text, button: button, fix: fix))
        }
        if online { add("net", 1, "Internet") } else { add("net", -1, s.t("No internet: \(s.name) can't talk until it's back", "Kein Internet: \(s.name) kann erst wieder sprechen, wenn es zurück ist")) }

        let problem = companion.aiProblem ?? (s.providerKind.isLive ? nil : SpeechEar.problem(SpeechEar.locale(s)))
        if let problem { add("ai", -1, problem, s.t("Set up", "Einrichten")) { go(.talk) } }
        else { add("ai", 1, s.t("Talks through ", "Spricht über ") + s.name(of: s.providerKind)) }

        if Companion.micAllowed { add("mic", 1, s.t("Microphone allowed", "Mikrofon erlaubt")) }
        else { add("mic", -1, s.t("The microphone isn't allowed yet", "Das Mikrofon ist noch nicht erlaubt"), allow) { Task { if await !companion.askMic() { openSystemSettings() } } } }

        if !s.cameraOn { add("cam", 0, s.t("Camera switched off", "Kamera ausgeschaltet"), change) { go(.senses) } }
        else if !Camera.exists { add("cam", -1, s.t("This device has no front camera", "Dieses Gerät hat keine Frontkamera")) }
        else if !Camera.allowed { add("cam", -1, s.t("The camera isn't allowed yet", "Die Kamera ist noch nicht erlaubt"), allow) { Task { if await !companion.askCamera() { openSystemSettings() } } } }
        else { add("cam", 1, companion.sight.seesFace() ? s.t("Camera: it sees you right now", "Kamera: sieht dich gerade") : s.t("Camera: nobody in view", "Kamera: niemand im Bild")) }

        if !companion.wakeProblem.isEmpty { add("wake", -1, companion.wakeProblem, change) { go(.talk) } }
        else if s.wakeWordOn { add("wake", 1, s.t("Listens for its name", "Hört auf seinen Namen"), change) { go(.talk) } }
        else { add("wake", 0, s.t("Doesn't listen for its name: tap the eyes to talk", "Hört nicht auf seinen Namen: zum Sprechen auf die Augen tippen"), change) { go(.talk) } }

        if s.neckOn { add("neck", companion.neckLink.connected ? 1 : -1, "Neck: " + companion.neckLink.state.words(s), open) { go(.neck) } }
        if s.deskOn {
            let news = companion.desk.news
            add("desk", companion.desk.connected ? 1 : -1, "Orbit Desk: " + (news.isEmpty ? s.t("not connected", "nicht verbunden") : news), open) { go(.agents) }
        }
        if s.webhookOn {
            let up = companion.webhook.running
            add("hook", up ? 1 : -1, up ? s.t("Webhook is listening", "Webhook empfängt") : "Webhook: " + companion.webhook.status, open) { go(.agents) }
        }
        let power = companion.power
        let heat = [s.t("comfortable", "angenehm"), s.t("warm, doing a little less", "warm, macht etwas weniger"), s.t("hot, resting", "heiß, ruht sich aus")][power.heat]
        add("heat", [1, 0, -1][power.heat], s.t("Temperature: ", "Temperatur: ") + heat)
        add("power", power.lowBattery ? -1 : 1, s.t("Battery", "Akku") + " \(Int(power.battery * 100)) %" + (power.charging ? s.t(", charging", ", lädt") : ""))
        return list
    }

    var body: some View {
        let s = companion.settings
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(spacing: 0) {
                    ForEach(checks) { check in
                        HStack(spacing: 12) {
                            Image(systemName: check.state > 0 ? "checkmark.circle.fill" : check.state == 0 ? "minus.circle" : "exclamationmark.triangle.fill")
                                .foregroundStyle(check.state > 0 ? Theme.good : check.state == 0 ? Theme.muted : Theme.warn)
                                .accessibilityLabel(check.state > 0 ? s.t("Working", "In Ordnung") : check.state == 0 ? s.t("Off", "Aus") : s.t("Needs attention", "Braucht Aufmerksamkeit"))
                            Text(check.text).foregroundStyle(Theme.ink)
                            Spacer()
                            if !check.button.isEmpty { Button(check.button, action: check.fix).buttonStyle(.borderless) }
                        }
                        .frame(minHeight: 40)
                    }
                }
            }
            .listRowBackground(Theme.panel)
        }
        .task {
            for await path in Self.network() { online = path }
        }
        Section(s.t("On the eyes", "Auf den Augen")) {
            Note(s.t("Tap: talk or stop. Double tap: sleep or wake. Press and hold: settings. Stroke across: petting (with music: next or previous).",
                     "Tippen: sprechen oder beenden. Doppelt tippen: schlafen oder wecken. Gedrückt halten: Einstellungen. Darüberstreichen: streicheln (mit Musik: vor oder zurück)."))
        }
    }

    private static func network() -> AsyncStream<Bool> {
        AsyncStream { out in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { out.yield($0.status == .satisfied) }
            out.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: .global())
        }
    }
}

extension NeckLink.State {
    func words(_ s: Settings) -> String {
        switch self {
        case .off: s.t("off", "aus")
        case .unauthorized: s.t("Bluetooth isn't allowed for Orbit", "Bluetooth ist für Orbit nicht erlaubt")
        case .bluetoothOff: s.t("Bluetooth is off", "Bluetooth ist aus")
        case .unsupported: s.t("this device has no Bluetooth LE", "dieses Gerät hat kein Bluetooth LE")
        case .searching: s.t("looking for it…", "wird gesucht …")
        case .connecting: s.t("connecting…", "verbindet …")
        case .connected: s.t("connected", "verbunden")
        case .updating: s.t("updating…", "wird aktualisiert …")
        case .notANeck: s.t("that device isn't an Orbit neck", "dieses Gerät ist kein Orbit-Neck")
        }
    }
}
