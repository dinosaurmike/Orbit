import Foundation
import Observation

/// Something an agent, a script or NOVA wants you to know.
struct AgentEvent: Equatable, Sendable {
    var id: String
    var kind: String
    var message: String
    var source: String
    var move = ""          // for "express": which reaction
}

/// What kind of news it is. The first four are Orbit Desk's; scripts may be more exact.
enum AgentKind: String, CaseIterable {
    case needsInput = "needs_input", testFailed = "test_failed", failed, buildDone = "build_done", done, info

    /// The words agents and build tools use.
    init?(_ word: String) {
        switch word.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_") {
        case "needs_input", "needs_you", "decision", "question", "approval", "permission", "waiting", "blocked": self = .needsInput
        case "test_failed", "tests_failed", "test_failure": self = .testFailed
        case "failed", "failure", "error", "build_failed", "crashed": self = .failed
        case "build_done", "build_finished", "build_succeeded", "deployed": self = .buildDone
        case "done", "success", "completed", "complete", "finished", "stop": self = .done
        case "info", "note", "message", "progress": self = .info
        default: return nil
        }
    }

    /// Lower = tell it first.
    var priority: Int { Self.allCases.firstIndex(of: self)! }
    var urgent: Bool { self == .needsInput }
    var move: String { switch self { case .needsInput: "alert"; case .testFailed, .failed: "sad"; case .buildDone, .done: "happy"; case .info: "perk" } }
    var sound: Sound { switch self { case .needsInput: .agentWaiting; case .testFailed, .failed: .agentFailed; case .buildDone, .done, .info: .agentDone } }
}

/// News waiting to be told. It is saved the moment it arrives, so it survives a restart; repeats are
/// dropped; and what matters most is said first.
@Observable final class AgentNews {
    static let queue = 20
    /// The same words from the same agent within this long are one piece of news.
    static let repeatWithin = 600.0
    private(set) var waiting: [AgentRecord] = []
    @ObservationIgnored private let memory: MemoryStore

    init(memory: MemoryStore) { self.memory = memory; load() }

    func load(now: Date = .now) {
        let all = memory.agentNews()
        memory.delete(all.filter { ($0.toldAt ?? $0.at) < now.addingTimeInterval(-2 * 86_400) })
        waiting = all.filter { $0.toldAt == nil && $0.at >= now.addingTimeInterval(-2 * 86_400) }.sorted(by: Self.first)
    }

    private static func first(_ a: AgentRecord, _ b: AgentRecord) -> Bool {
        let p = AgentKind(rawValue: a.kind)?.priority ?? 9, q = AgentKind(rawValue: b.kind)?.priority ?? 9
        return p == q ? a.at < b.at : p < q
    }

    static func fingerprint(_ kind: AgentKind, _ source: String, _ message: String) -> String {
        [kind.rawValue, source, message].map { $0.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }.joined(separator: "|")
    }

    static func clean(_ text: String, _ limit: Int) -> String {
        String(String(text.map { $0.isNewline || $0.asciiValue.map { $0 < 32 } == true ? " " : $0 }).split(separator: " ").joined(separator: " ").prefix(limit))
    }

    /// Takes it in; nil if it's a repeat or nonsense.
    @discardableResult func add(_ event: AgentEvent, now: Date = .now) -> AgentRecord? {
        guard let kind = AgentKind(event.kind) else { return nil }
        let source = Self.clean(event.source, 60), text = Self.clean(event.message, 240)
        let mark = Self.fingerprint(kind, source, text)
        let known = memory.agentNews()
        if known.contains(where: { $0.id == event.id || ($0.fingerprint == mark && now.timeIntervalSince($0.at) < Self.repeatWithin) }) { return nil }
        // Finished, or asking something new: what it asked before no longer matters
        if kind != .info { for old in waiting where old.source == source && old.kind == AgentKind.needsInput.rawValue { old.toldAt = now } }
        let record = AgentRecord(id: event.id, at: now, kind: kind.rawValue, source: source, text: text, fingerprint: mark)
        memory.insert(record)
        load(now: now)
        // Too much to tell: the least important, oldest goes
        while waiting.count > Self.queue, let least = waiting.last { least.toldAt = now; waiting.removeLast(); memory.save() }
        return record
    }

    /// An agent is waiting for you: the eyes' edge glows blue until you've been told.
    var needsYou: Bool { waiting.contains { $0.kind == AgentKind.needsInput.rawValue } }

    func told(_ records: [AgentRecord], now: Date = .now) {
        records.forEach { $0.toldAt = now }
        memory.save()
        load(now: now)
    }

    /// What Orbit says: one or two short sentences.
    static func spoken(_ news: [(kind: AgentKind, source: String, text: String)], away: Bool, german: Bool) -> String {
        func one(_ e: (kind: AgentKind, source: String, text: String), _ full: Bool) -> String {
            let who = e.source.isEmpty ? (german ? "Dein Agent" : "Your agent") : e.source
            let what: String = switch e.kind {
            case .needsInput: german ? "\(who) braucht dich" : "\(who) needs you"
            case .testFailed: german ? "Bei \(who) ist ein Test fehlgeschlagen" : "\(who) has a failing test"
            case .failed: german ? "\(who) hat ein Problem" : "\(who) hit a problem"
            case .buildDone: german ? "\(who) hat den Build fertig" : "\(who) finished the build"
            case .done: german ? "\(who) ist fertig" : "\(who) is done"
            case .info: german ? "Neues von \(who)" : "News from \(who)"
            }
            guard full, let end = e.text.last else { return what + "." }
            return what + ": " + e.text + (".?!…".contains(end) ? "" : ".")
        }
        let start = away ? (german ? "Während du weg warst: " : "While you were away: ") : ""
        if news.count == 1 { return start + one(news[0], true) }
        // Several: what matters most first, without the details (except one that needs you)
        let sorted = news.enumerated().sorted { ($0.element.kind.priority, $0.offset) < ($1.element.kind.priority, $1.offset) }.map(\.element)
        let said = sorted.prefix(3).enumerated().map { one($1, $0 == 0 && $1.kind == .needsInput) }.joined(separator: " ")
        let more = sorted.count - 3
        return start + said + (more > 0 ? (german ? " Und \(more) weitere." : " And \(more) more.") : "")
    }

    static func spoken(_ records: [AgentRecord], away: Bool, german: Bool) -> String {
        spoken(records.map { (AgentKind(rawValue: $0.kind) ?? .info, $0.source, $0.text) }, away: away, german: german)
    }
}
