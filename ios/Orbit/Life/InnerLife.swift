import Foundation
import Observation

/// Orbit's own life between conversations: once a day, while idle, it does a little homework on its hobby
/// and writes a journal entry about it, so it can tell you what it's been up to.
@Observable final class InnerLife {
    private(set) var status = ""
    private(set) var working = false
    @ObservationIgnored private var retryAt = 0.0
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let memory: MemoryStore
    /// One text question, with web search if the brain has it.
    @ObservationIgnored var ask: (_ prompt: String, _ search: Bool) async throws -> String = { _, _ in throw OrbitError(tr("no AI set up yet", "noch keine KI eingerichtet")) }

    init(settings: Settings, memory: MemoryStore) { self.settings = settings; self.memory = memory }

    var due: Bool { settings.innerLifeOn && !working && settings.lastHomework != Day.text() && uptime() >= retryAt }

    func doHomework() {
        guard !working else { return }
        working = true
        status = tr("Doing homework…", "Macht Hausaufgaben …")
        Task {
            defer { working = false }
            do {
                let prompt = prompt()
                let reply: String
                do { reply = try await ask(prompt, true) } catch { reply = try await ask(prompt, false) }   // search not allowed
                guard let (hobby, entry) = Self.read(reply) else { throw OrbitError(tr("the answer made no sense", "die Antwort ergab keinen Sinn")) }
                if !hobby.isEmpty { settings.hobby = hobby }
                if !entry.isEmpty { memory.add(.journal, entry) }
                settings.lastHomework = Day.text()
                status = tr("Done for today", "Für heute fertig")
            } catch {
                // Often the free daily limit: wait a few hours rather than asking every 30 seconds
                retryAt = uptime() + 3 * 3600
                status = tr("Homework didn't work: \(error.localizedDescription)", "Die Hausaufgaben haben nicht geklappt: \(error.localizedDescription)")
            }
        }
    }

    static func read(_ reply: String) -> (hobby: String, entry: String)? {
        guard let from = reply.firstIndex(of: "{"), let to = reply.lastIndex(of: "}"), from < to,
              let json = JSON.object(String(reply[from...to])) else { return nil }
        return (json.string("hobby"), json.string("entry"))
    }

    private func prompt() -> String {
        var t = "You are \(settings.name), a small desktop companion: two round eyes on a phone screen on someone's desk. "
            + "Between conversations you have your own little life, and today it's homework time.\n\n"
        t += settings.hobby.isEmpty
            ? "You don't have a hobby yet. Pick one that suits a curious little desk companion and that you can learn about online "
                + "(for example astronomy, bird calls, origami, the history of clocks, cooking around the world).\n"
            : "Your hobby is: \(settings.hobby).\n"
        let recent = memory.lines(.journal).suffix(8)
        if !recent.isEmpty { t += "Your recent journal:\n" + recent.map { "- \(MemoryStore.dated($0))\n" }.joined() }
        t += "\nToday, learn one real, interesting new thing about your hobby (search the web) that isn't already in your journal. "
            + "Then write a journal entry of 2 or 3 short, casual sentences, in the first person, about what you learned and how you "
            + "feel about it. Every so often, interests drift: if it feels natural, you may move on to a related new hobby, and say so "
            + "in the entry.\(settings.german ? " Write in German." : "")\n\n"
            + "Reply with only this JSON: {\"hobby\": \"your hobby now\", \"entry\": \"today's journal entry\"}"
        return t
    }
}
