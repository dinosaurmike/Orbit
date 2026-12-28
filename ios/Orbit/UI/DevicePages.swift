import SwiftUI

/// The optional ESP32 neck: connection, calibration, moving it by hand, and its safe limits.
struct NeckPage: View {
    let companion: Companion
    @Bindable var settings: Settings
    @State private var calibrating = false

    var body: some View {
        let s = settings, link = companion.neckLink
        Section {
            Choice(s.t("Orbit has a neck", "Orbit hat einen Neck"), s.t("Two servos on an ESP32, over Bluetooth. Everything else works without it.", "Zwei Servos an einem ESP32, über Bluetooth. Alles andere funktioniert auch ohne."),
                   Binding { s.neckOn } set: { s.neckOn = $0; companion.applySettings() })
            if s.neckOn {
                HStack {
                    Text(link.state.words(s).capitalizedFirst + (link.firmware > 0 ? " · Firmware \(link.firmware)" : "")).foregroundStyle(link.connected ? Theme.good : Theme.warn)
                    Spacer()
                    if link.state == .unauthorized { Button(s.t("iOS Settings", "iOS-Einstellungen"), action: openSystemSettings).buttonStyle(.borderless) }
                    else { Button(s.t("Search again", "Neu suchen")) { link.forget() }.buttonStyle(.borderless) }
                }
                .listRowBackground(Theme.panel)
                if link.updateAvailable { Button(s.t("Update the neck to version \(link.bundled?.version ?? 0) (about a minute)", "Neck auf Version \(link.bundled?.version ?? 0) aktualisieren (etwa eine Minute)")) { link.updateFirmware() }.listRowBackground(Theme.panel) }
                if link.state == .updating { ProgressView(value: link.updateProgress).listRowBackground(Theme.panel) }
                if !link.updateNote.isEmpty { Note(link.updateNote) }
            }
        }
        if s.neckOn {
            Section(s.t("Move it by hand", "Von Hand bewegen")) {
                AimPad(companion: companion, settings: settings).listRowBackground(Theme.panel)
                HStack {
                    Button(s.t("Straight ahead", "Geradeaus")) { companion.neck.manualAim = (0, 0) }
                    Button(s.t("Let go", "Loslassen")) { companion.neck.manualAim = nil; companion.neck.holdStill = false }
                    ForEach(["nod", "shake"].filter { Moves.all[$0] != nil }, id: \.self) { move in Button(move) { companion.neck.manualAim = nil; companion.show(move) } }
                }
                .buttonStyle(.bordered)
                .listRowBackground(Theme.panel)
            }
            Section(s.t("1. Straight ahead", "1. Geradeaus")) {
                Choice(s.t("Hold still to calibrate", "Zum Kalibrieren stillhalten"), s.t("The head goes to the middle. Adjust until the phone faces you squarely.", "Der Kopf geht in die Mitte. Verstelle, bis das iPhone dich gerade ansieht."),
                       Binding { calibrating } set: { calibrating = $0; companion.neck.holdStill = $0; companion.neck.manualAim = nil })
                Centre(title: s.t("Turn", "Drehen"), value: $settings.panCenter, range: 90...180)
                Centre(title: s.t("Tilt", "Neigen"), value: $settings.tiltCenter, range: 45...135)
            }
            Section(s.t("2. Directions", "2. Richtungen")) {
                Choice(s.t("Flip turn", "Drehung umkehren"), s.t("If it turns away from you.", "Wenn es sich von dir wegdreht."), $settings.flipPan)
                Choice(s.t("Flip tilt", "Neigung umkehren"), s.t("If it looks up when it should look down.", "Wenn es nach oben statt nach unten schaut."), $settings.flipTilt)
                Choice(s.t("Hangs upside down", "Hängt kopfüber"), s.t("From a shelf or the ceiling.", "An einem Regal oder der Decke."), $settings.hanging)
            }
            Section(s.t("3. Safe limits", "3. Sichere Grenzen")) {
                Note(s.t("Start small and widen them while you watch the cables and the case. The firmware has hard limits of its own on top.", "Klein anfangen und erweitern, während du Kabel und Gehäuse im Blick hast. Die Firmware hat zusätzlich eigene feste Grenzen."))
                Amount(s.t("Turn", "Drehen"), "", "± \(Int(s.panRange))°", $settings.panRange, 15...90, step: 1)
                Amount(s.t("Look up", "Nach oben"), "", "\(Int(s.tiltUp))°", $settings.tiltUp, 5...40, step: 1)
                Amount(s.t("Look down", "Nach unten"), "", "\(Int(s.tiltDown))°", $settings.tiltDown, 5...45, step: 1)
            }
            Section(s.t("How it follows you", "Wie es dir folgt")) {
                Picker(s.t("Watching", "Beobachten"), selection: Binding { s.watchZone < 0.08 ? 0.06 : s.watchZone > 0.14 ? 0.18 : 0.10 } set: { s.watchZone = $0 }) {
                    Text(s.t("Closely", "Genau")).tag(0.06); Text(s.t("Naturally", "Natürlich")).tag(0.10); Text(s.t("Loosely", "Locker")).tag(0.18)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Theme.panel)
                Amount(s.t("Turn speed", "Tempo"), "", String(format: "%.1f", s.neckFollow), $settings.neckFollow, 0.3...2)
            }
        }
    }
}

private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }

/// One degree at a time: a slider is too coarse to get a head straight.
private struct Centre: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        Stepper(value: $value, in: range, step: 1) { HStack { Text(title).foregroundStyle(Theme.ink); Spacer(); Text("\(Int(value))°").monospacedDigit().foregroundStyle(Theme.muted) } }
            .listRowBackground(Theme.panel)
    }
}

/// Drag the dot and the head follows, within your limits.
private struct AimPad: View {
    let companion: Companion
    let settings: Settings
    var body: some View {
        let s = settings
        TimelineView(.periodic(from: .now, by: 0.05)) { _ in
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height, middle = h * s.tiltUp / (s.tiltUp + s.tiltDown)
                let pan = companion.neck.pan, tilt = companion.neck.tilt
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12).fill(Theme.backdrop)
                    Path { p in p.move(to: CGPoint(x: w / 2, y: 0)); p.addLine(to: CGPoint(x: w / 2, y: h)); p.move(to: CGPoint(x: 0, y: middle)); p.addLine(to: CGPoint(x: w, y: middle)) }.stroke(Theme.muted.opacity(0.3))
                    Circle().fill(Theme.accent).frame(width: 26, height: 26)
                        .position(x: w / 2 + pan / s.panRange * w / 2, y: middle + (tilt > 0 ? tilt / s.tiltDown * (h - middle) : tilt / s.tiltUp * middle))
                    Text("\(Int(pan))° / \(Int(tilt))°").font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted).padding(8)
                }
                .contentShape(.rect)
                .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let x = drag.location.x.clamped(to: 0...w), y = drag.location.y.clamped(to: 0...h)
                    companion.neck.holdStill = false
                    companion.neck.manualAim = ((x / w * 2 - 1) * s.panRange, y > middle ? (y - middle) / (h - middle) * s.tiltDown : (y - middle) / middle * s.tiltUp)
                })
            }
        }
        .frame(height: 150)
        .accessibilityElement()
        .accessibilityLabel(s.t("Head position", "Kopfposition"))
        .accessibilityValue(s.t("Turn \(Int(companion.neck.pan)), tilt \(Int(companion.neck.tilt)) degrees", "Drehung \(Int(companion.neck.pan)), Neigung \(Int(companion.neck.tilt)) Grad"))
        .accessibilityAdjustableAction { way in
            let now = companion.neck.manualAim ?? (companion.neck.pan, companion.neck.tilt)
            companion.neck.manualAim = ((now.pan + (way == .increment ? 5 : -5)).clamped(to: -s.panRange...s.panRange), now.tilt)
        }
    }
}

struct DevicePage: View {
    let companion: Companion
    @Bindable var settings: Settings

    private func hour(_ h: Double) -> String { String(format: "%02d:%02d", Int(h), Int((h * 60).rounded()) % 60) }

    var body: some View {
        let s = settings
        Section(s.t("Always on the desk", "Immer auf dem Schreibtisch")) {
            Appliance(companion: companion, settings: settings)
            Amount(s.t("Doze with nobody around", "Dösen, wenn niemand da ist"), s.t("The eyes dim and drift, which protects the screen.", "Die Augen dimmen und wandern, das schont das Display."), s.t("\(Int(s.dozeAfter)) min", "\(Int(s.dozeAfter)) Min."), $settings.dozeAfter, 1...30, step: 1)
            Amount(s.t("Then fall asleep", "Danach einschlafen"), "", s.sleepAfterDoze < 1 ? s.t("never", "nie") : s.t("after \(Int(s.sleepAfterDoze)) min", "nach \(Int(s.sleepAfterDoze)) Min."), $settings.sleepAfterDoze, 0...60, step: 1)
        }
        Section(s.t("Night", "Nacht")) {
            Choice(s.t("Dim at night", "Nachts dimmen"), "", $settings.nightOn)
            if s.nightOn {
                Amount(s.t("Starts", "Beginnt"), "", hour(s.nightStart), $settings.nightStart, 17...23.5, step: 0.5)
                Amount(s.t("Ends", "Endet"), "", hour(s.nightEnd), $settings.nightEnd, 4...11, step: 0.5)
                Choice(s.t("Sleep through the night", "Nachts durchschlafen"), s.t("A double tap still wakes it.", "Doppelt tippen weckt es trotzdem."), $settings.nightSleep)
            }
        }
        Section(s.t("Eye tracking", "Blickverfolgung")) {
            Amount(s.t("Side to side", "Seitwärts"), "", String(format: "%.1f", s.gainX), $settings.gainX, 0.5...4)
            Amount(s.t("Up and down", "Auf und ab"), "", String(format: "%.1f", s.gainY), $settings.gainY, 0.5...6)
            Choice(s.t("Flip side to side", "Seiten vertauschen"), s.t("If the eyes move away from you.", "Wenn die Augen von dir wegschauen."), $settings.flipX)
        }
        Section(s.t("About", "Über")) {
            Note(s.t("Orbit for iOS \(Self.version). Based on Orbit by Mike Warren (dinosaurmike) and the Orbit contributors, under the MIT licence.", "Orbit für iOS \(Self.version). Basiert auf Orbit von Mike Warren (dinosaurmike) und den Orbit-Mitwirkenden, unter der MIT-Lizenz."))
            Link("github.com/dinosaurmike/Orbit", destination: URL(string: "https://github.com/dinosaurmike/Orbit")!).listRowBackground(Theme.panel)
            DisclosureGroup(s.t("Licences", "Lizenzen")) { Note(Self.licences) }.listRowBackground(Theme.panel)
            Button(s.t("Replay the first wake-up", "Erstes Aufwachen wiederholen")) { s.hatched = false; companion.closeSettings() }.listRowBackground(Theme.panel)
            Button(s.t("Run the setup again", "Einrichtung noch einmal starten")) { s.setupDone = false; companion.closeSettings() }.listRowBackground(Theme.panel)
        }
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    static var licences: String {
        Bundle.main.url(forResource: "LICENSES", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}

/// Also used in the first-time setup.
struct Appliance: View {
    let companion: Companion
    @Bindable var settings: Settings
    var body: some View {
        let s = settings
        Choice(s.t("Keep the screen on", "Display anlassen"), s.t("While Orbit is open. Best on a charger.", "Solange Orbit offen ist. Am besten am Ladegerät."),
               Binding { s.applianceOn } set: { s.applianceOn = $0; companion.power.keepAwake(true) })
        Choice(s.t("Set the brightness by itself", "Helligkeit selbst regeln"), s.t("Bright with you, dim when dozing. Yours comes back when you leave Orbit.", "Hell mit dir, dunkel beim Dösen. Deine kommt zurück, wenn du Orbit verlässt."),
               Binding { s.smartBrightness } set: { s.smartBrightness = $0; companion.power.light(asleep: false, dozing: false) })
        if s.smartBrightness { Amount(s.t("Brightest", "Höchstens"), "", "\(Int(s.brightnessMax * 100)) %", $settings.brightnessMax, 0.2...1) }
        Note(s.t("To keep others in Orbit: iOS Settings → Accessibility → Guided Access, then triple-press the side button here. ", "Damit niemand Orbit verlässt: iOS-Einstellungen → Bedienungshilfen → Geführter Zugriff, dann hier dreimal die Seitentaste drücken. ")
             + (UIAccessibility.isGuidedAccessEnabled ? s.t("It's on now.", "Ist gerade an.") : s.t("It's off now.", "Ist gerade aus.")))
    }
}
