import Foundation
import Testing
@testable import Orbit

@MainActor struct MemoryTests {
    private let memory = MemoryStore(inMemory: true)

    @Test func keepsTheNewestNotes() {
        for i in 0..<85 { memory.add(.note, "note \(i)", at: Date(timeIntervalSince1970: Double(i))) }
        let notes = memory.lines(.note)
        #expect(notes.count == 80 && notes.first?.text == "note 5" && notes.last?.text == "note 84")
        memory.add(.note, "  \n ")
        #expect(memory.lines(.note).count == 80)
    }
    @Test func searchesTheDiary() {
        memory.add(.diary, "Talked about the garden"); memory.add(.diary, "Fixed a bug in Orbit")
        #expect(memory.searchDiary("garden plans").contains("garden") && !memory.searchDiary("garden plans").contains("bug"))
        #expect(memory.searchDiary("holiday").hasPrefix("Nothing"))
    }
    @Test func messagesArriveOnceAndTheSenderHears() {
        memory.leaveMessage(to: "Sarah Jones", from: "Darko", text: "Dinner at 7")
        #expect(memory.messages(for: "Tom").isEmpty)
        #expect(memory.takeMessages(for: "sarah").map(\.text) == ["Dinner at 7"])
        #expect(memory.takeMessages(for: "sarah").isEmpty)
        #expect(memory.takeReceipts(for: "darko").count == 1 && memory.takeReceipts(for: "darko").isEmpty)
    }
    @Test func logsAConversation() {
        memory.beginTalk("You tapped it", on: true)
        memory.note(.heard, "Hel"); memory.note(.heard, "lo"); memory.note(.said, "Hi!"); memory.note(.heard, "Bye")
        memory.endTalk("done")
        #expect(memory.talks().first?.map(\.text) == ["You tapped it", "Hello", "Hi!", "Bye", "done"])
        memory.beginTalk("off", on: false); memory.note(.heard, "secret")
        #expect(memory.talks().count == 1)
        for _ in 0..<12 { memory.beginTalk("again", on: true); memory.endTalk("x") }
        #expect(memory.talks().count == 10)
    }
    @Test func forgetsEverything() {
        memory.add(.note, "x"); memory.add(.journal, "y"); memory.meet("Darko", print: Data([1])); memory.leaveMessage(to: "a", from: "b", text: "c")
        memory.addReminder(at: .now.addingTimeInterval(60), "tea"); memory.played("Song", by: "Band", focusing: false); memory.beginTalk("t", on: true)
        AgentNews(memory: memory).add(AgentEvent(id: "1", kind: "done", message: "m", source: "s"))
        memory.eraseAll()
        #expect(MemoryLine.Kind.allCases.allSatisfy { memory.lines($0).isEmpty })
        #expect(memory.people().isEmpty && memory.messages().isEmpty && memory.reminders.isEmpty && memory.music().isEmpty && memory.agentNews().isEmpty && memory.talks().isEmpty)
    }
    @Test func reminders() throws {
        let now = Date.now
        #expect(Toolbox.setReminder(["what": "tea", "in_minutes": 5], memory, now: now).hasPrefix("Set"))
        let half = try #require(memory.soonest(now.addingTimeInterval(150)))
        #expect(abs(half.left - 0.5) < 0.01)
        #expect(!Toolbox.setReminder(["what": "x", "in_minutes": -5], memory, now: now).hasPrefix("Set"))
        #expect(!Toolbox.setReminder(["what": "x", "at": "25:00"], memory, now: now).hasPrefix("Set"))
        #expect(Toolbox.setReminder(["what": "call", "at": "07:30"], memory, now: now).hasPrefix("Set"))
        let call = try #require(memory.reminders.first { $0.what == "call" })
        #expect(call.at > now && call.at.timeIntervalSince(now) <= 90_000)
        #expect(Toolbox.cancelReminder("tea", memory).contains("tea") && memory.reminders.count == 1)
    }
}

@MainActor struct WeatherTests {
    @Test func dayPhrases() {
        for (said, meant) in ["": "now", "today": "now", "tonight": "now", "this week": "week", "forecast": "week", "on Saturday": "saturday", "this Friday": "friday", "Morgen": "tomorrow"] { #expect(Weather.normalize(said) == meant, "\(said)") }
    }
    @Test func theRightAustin() {
        let austins = [Weather.Place(name: "Austin", latitude: 43.66, longitude: -92.97, admin1: "Minnesota", admin2: nil, country: "United States", country_code: "US"),
                       Weather.Place(name: "Austin", latitude: 30.26, longitude: -97.74, admin1: "Texas", admin2: nil, country: "United States", country_code: "US")]
        #expect(Weather.best(austins, hint: "tx")?.label == "Austin, Texas, United States")
        #expect(Weather.best(austins, hint: "tx, usa")?.latitude == 30.26)
        #expect(Weather.best([], hint: "tx") == nil)
    }
    @Test func units() { #expect(Weather.temp(20, true) == "68°F" && Weather.temp(-0.4, false) == "0°C") }
}

@MainActor @Suite(.serialized) struct SettingsTests {
    @Test func staysSaved() {
        let s = freshSettings()
        s.userName = "Darko"; s.panRange = 33; s.geminiKey = " abc \n"
        let again = Settings()
        #expect(again.userName == "Darko" && again.panRange == 33 && again.geminiKey == "abc")
        #expect(!Settings.defaults.dictionaryRepresentation().values.contains { ($0 as? String) == "abc" })   // only in the Keychain
        s.geminiKey = ""
        #expect(Settings().geminiKey.isEmpty)
    }
    @Test func presetsAreRecognised() {
        let s = freshSettings()
        for preset in PrivacyPreset.allCases { s.apply(preset); #expect(s.privacyPreset == preset) }
    }
    @Test func hotStaysRestingUntilItsCool() {
        #expect(Power.heat(.critical, was: 0) == 2 && Power.heat(.serious, was: 2) == 2 && Power.heat(.serious, was: 0) == 1 && Power.heat(.fair, was: 2) == 0)
    }
}
