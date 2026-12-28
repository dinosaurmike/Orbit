import Foundation
import Observation
import SwiftData

/// One remembered line: a note about you, a diary entry, a little moment, or its own journal.
@Model final class MemoryLine {
    enum Kind: String, CaseIterable { case note, diary, moment, journal }
    var kind: String
    var at: Date
    var text: String
    init(kind: Kind, at: Date, text: String) { self.kind = kind.rawValue; self.at = at; self.text = text }
}

/// A message left for someone in the home. `deliveredAt` set = passed on, and the sender not told yet.
@Model final class HomeMessage {
    var at: Date
    var to: String
    var from: String
    var text: String
    var deliveredAt: Date?
    init(at: Date, to: String, from: String, text: String) { self.at = at; self.to = to; self.from = from; self.text = text }
}

@Model final class Reminder {
    var at: Date
    var setAt: Date
    var what: String
    init(at: Date, setAt: Date, what: String) { self.at = at; self.setAt = setAt; self.what = what }
}

/// Somebody it knows by face: numbers describing the face, never a photo.
@Model final class KnownPerson {
    var name: String
    var print: Data
    var metAt: Date
    init(name: String, print: Data, metAt: Date) { self.name = name; self.print = print; self.metAt = metAt }
}

@Model final class PlayedMusic {
    var at: Date
    var title: String
    var artist: String
    var focusing: Bool
    var liked: Bool
    init(at: Date, title: String, artist: String, focusing: Bool, liked: Bool = false) {
        self.at = at; self.title = title; self.artist = artist; self.focusing = focusing; self.liked = liked
    }
}

/// News from a coding agent, script or NOVA. Kept until told (and a while after, so repeats are recognised).
@Model final class AgentRecord {
    @Attribute(.unique) var id: String
    var at: Date
    var kind: String
    var source: String
    var text: String
    var fingerprint: String
    var toldAt: Date?
    init(id: String, at: Date, kind: String, source: String, text: String, fingerprint: String) {
        self.id = id; self.at = at; self.kind = kind; self.source = source; self.text = text; self.fingerprint = fingerprint
    }
}

/// One line of the detailed conversation log (Settings → Privacy).
@Model final class TalkLine {
    enum Kind: String { case begin, heard, said, tool, photo, note, end }
    var talk: UUID
    var at: Date
    var kind: String
    var text: String
    init(talk: UUID, at: Date, kind: Kind, text: String) { self.talk = talk; self.at = at; self.kind = kind.rawValue; self.text = text }
}

/// Everything Orbit remembers. It stays on this iPhone: no iCloud, and left out of backups. Lists the
/// eyes ask about many times a second (reminders) are kept in memory; the rest is read when needed.
@Observable final class MemoryStore {
    static let maxNotes = 80, maxDiary = 300, maxMoments = 120, maxJournal = 30
    static let models: [any PersistentModel.Type] = [
        MemoryLine.self, HomeMessage.self, Reminder.self, KnownPerson.self, PlayedMusic.self, AgentRecord.self, TalkLine.self
    ]

    @ObservationIgnored let context: ModelContext
    private(set) var reminders: [Reminder] = []
    /// Goes up with every change, so open settings pages refresh.
    private(set) var version = 0
    @ObservationIgnored private var talk: UUID?

    init(inMemory: Bool = false) {
        let schema = Schema(Self.models)
        func open(_ configuration: ModelConfiguration) throws -> ModelContainer {
            try ModelContainer(for: schema, configurations: configuration)
        }
        let container: ModelContainer
        if inMemory {
            container = try! open(ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        } else {
            var folder = URL.applicationSupportDirectory.appending(path: "Memory", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                     attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
            let file = folder.appending(path: "orbit.store")
            do {
                container = try open(ModelConfiguration(schema: schema, url: file, cloudKitDatabase: .none))
            } catch {
                // Never lose the old file silently: put it aside and start fresh
                log.error("Memory couldn't be opened: \(error.localizedDescription, privacy: .public)")
                for suffix in ["", "-wal", "-shm"] {
                    let old = URL(filePath: file.path() + suffix)
                    try? FileManager.default.moveItem(at: old, to: URL(filePath: old.path() + ".broken-\(Int(Date.now.timeIntervalSince1970))"))
                }
                container = (try? open(ModelConfiguration(schema: schema, url: file, cloudKitDatabase: .none)))
                    ?? (try! open(ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)))
            }
        }
        context = ModelContext(container)
        loadReminders()
    }

    private func fetch<T: PersistentModel>(_ type: T.Type, _ filter: Predicate<T>? = nil, by sort: [SortDescriptor<T>] = [], limit: Int? = nil) -> [T] {
        var descriptor = FetchDescriptor(predicate: filter, sortBy: sort)
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    func save() {
        do { try context.save() } catch { log.error("Memory couldn't be saved: \(error.localizedDescription, privacy: .public)") }
        version += 1
    }

    private func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Notes, diary, moments, journal

    /// Oldest first.
    func lines(_ kind: MemoryLine.Kind) -> [MemoryLine] {
        let raw = kind.rawValue
        return fetch(MemoryLine.self, #Predicate { $0.kind == raw }, by: [SortDescriptor(\.at)])
    }

    func add(_ kind: MemoryLine.Kind, _ text: String, at: Date = .now) {
        let clean = oneLine(text)
        guard !clean.isEmpty else { return }
        context.insert(MemoryLine(kind: kind, at: at, text: clean))
        let keep = switch kind { case .note: Self.maxNotes; case .diary: Self.maxDiary; case .moment: Self.maxMoments; case .journal: Self.maxJournal }
        for old in lines(kind).dropLast(keep) { context.delete(old) }
        save()
    }

    func remove(_ line: MemoryLine) { context.delete(line); save() }

    /// Dated the way Orbit reads them: "2026-10-28: Has a dog called Biscuit".
    static func dated(_ line: MemoryLine) -> String {
        (line.kind == MemoryLine.Kind.diary.rawValue ? Day.stamp(line.at) : Day.text(line.at)) + ": " + line.text
    }

    /// "What did we talk about in October?": diary lines with any of the words (or "2026-10").
    func searchDiary(_ words: String) -> String {
        let wanted = words.lowercased().split(whereSeparator: { " ,".contains($0) }).map(String.init).filter { $0.count > 2 || $0.contains("-") }
        let all = lines(.diary).map(Self.dated)
        if all.isEmpty { return "Your diary is empty so far." }
        let found = wanted.isEmpty ? all : all.filter { line in wanted.contains { line.lowercased().contains($0) } }
        return found.isEmpty ? "Nothing in your diary about that." : found.suffix(15).joined(separator: "\n")
    }

    // MARK: Messages for people

    /// "Sarah" matches "sarah" and "Sarah Jones".
    static func isFor(_ to: String, _ name: String) -> Bool {
        let a = to.trimmingCharacters(in: .whitespaces).lowercased(), b = name.trimmingCharacters(in: .whitespaces).lowercased()
        return !a.isEmpty && !b.isEmpty && a.split(separator: " ")[0] == b.split(separator: " ")[0]
    }

    /// Waiting messages from the last two weeks.
    func messages(for name: String? = nil) -> [HomeMessage] {
        let oldest = Date.now.addingTimeInterval(-14 * 86_400)
        return fetch(HomeMessage.self, #Predicate { $0.deliveredAt == nil && $0.at > oldest }, by: [SortDescriptor(\.at)])
            .filter { name == nil || Self.isFor($0.to, name!) }
    }

    func leaveMessage(to: String, from: String, text: String) {
        context.insert(HomeMessage(at: .now, to: oneLine(to), from: oneLine(from), text: oneLine(text)))
        for old in messages().dropLast(50) { context.delete(old) }
        save()
    }

    /// Hands over `name`'s messages. They stay as receipts until the sender has been told.
    func takeMessages(for name: String) -> [HomeMessage] {
        let mine = messages(for: name)
        guard !mine.isEmpty else { return [] }
        for message in mine { message.deliveredAt = .now }
        let done = fetch(HomeMessage.self, #Predicate { $0.deliveredAt != nil }, by: [SortDescriptor(\.at)])
        for old in done.dropLast(30) where !mine.contains(old) { context.delete(old) }
        save()
        return mine
    }

    /// What `name` left that has been delivered since (told once, then forgotten).
    func takeReceipts(for name: String) -> [(to: String, text: String, at: Date)] {
        let mine = fetch(HomeMessage.self, #Predicate { $0.deliveredAt != nil }, by: [SortDescriptor(\.at)]).filter { Self.isFor($0.from, name) }
        guard !mine.isEmpty else { return [] }
        let told = mine.map { ($0.to, $0.text, $0.deliveredAt ?? $0.at) }
        mine.forEach(context.delete)
        save()
        return told
    }

    // MARK: Reminders and timers

    private func loadReminders() { reminders = fetch(Reminder.self, by: [SortDescriptor(\.at)]) }

    func addReminder(at: Date, _ what: String, now: Date = .now) {
        let clean = oneLine(what)
        context.insert(Reminder(at: at, setAt: now, what: clean.isEmpty ? "Timer" : clean))
        save()
        loadReminders()
    }

    func removeReminders(where match: (Reminder) -> Bool) {
        let gone = reminders.filter(match)
        guard !gone.isEmpty else { return }
        gone.forEach(context.delete)
        save()
        loadReminders()
    }

    /// For the countdown ring: how much time is left (1 = just set, 0 = now) on the next one within the hour.
    func soonest(_ now: Date = .now) -> (left: Double, what: String)? {
        guard let next = reminders.first(where: { $0.at > now && $0.at.timeIntervalSince(now) <= 3600 }) else { return nil }
        let total = max(next.at.timeIntervalSince(next.setAt), 0.001)
        return ((next.at.timeIntervalSince(now) / total).clamped(to: 0...1), next.what)
    }

    // MARK: Faces

    func people() -> [KnownPerson] { fetch(KnownPerson.self, by: [SortDescriptor(\.name)]) }

    func meet(_ name: String, print: Data) {
        for old in people() where old.name.lowercased() == name.lowercased() { context.delete(old) }
        context.insert(KnownPerson(name: name, print: print, metAt: .now))
        save()
    }

    func forget(_ person: KnownPerson) { context.delete(person); save() }

    // MARK: Music

    func played(_ title: String, by artist: String, focusing: Bool) {
        context.insert(PlayedMusic(at: .now, title: title, artist: artist, focusing: focusing))
        for old in fetch(PlayedMusic.self, by: [SortDescriptor(\.at, order: .reverse)]).dropFirst(200) { context.delete(old) }
        save()
    }

    func music() -> [PlayedMusic] { fetch(PlayedMusic.self, by: [SortDescriptor(\.at, order: .reverse)]) }

    // MARK: News from agents

    func agentNews() -> [AgentRecord] { fetch(AgentRecord.self, by: [SortDescriptor(\.at)]) }
    func insert(_ record: AgentRecord) { context.insert(record); save() }
    func delete(_ records: [AgentRecord]) { guard !records.isEmpty else { return }; records.forEach(context.delete); save() }

    // MARK: The detailed conversation log: the last 10 conversations, up to 300 lines each

    func beginTalk(_ why: String, on: Bool) {
        guard on else { talk = nil; return }
        let id = UUID()
        talk = id
        context.insert(TalkLine(talk: id, at: .now, kind: .begin, text: why))
        let begins = fetch(TalkLine.self, #Predicate { $0.kind == "begin" }, by: [SortDescriptor(\.at, order: .reverse)])
        let old = Set(begins.dropFirst(10).map(\.talk))
        if !old.isEmpty { for line in fetch(TalkLine.self) where old.contains(line.talk) { context.delete(line) } }
        save()
    }

    func note(_ kind: TalkLine.Kind, _ text: String) {
        guard let talk, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let sofar = fetch(TalkLine.self, #Predicate { $0.talk == talk }, by: [SortDescriptor(\.at)])
        // What's said arrives a few words at a time: keep it as one line until the other one speaks
        if let last = sofar.last, last.kind == kind.rawValue, kind == .heard || kind == .said {
            last.text += text
        } else if sofar.count < 300 {
            context.insert(TalkLine(talk: talk, at: .now, kind: kind, text: text))
        }
        save()
    }

    func endTalk(_ why: String) {
        guard talk != nil else { return }
        note(.end, why)
        talk = nil
    }

    /// Newest conversation first, each with its lines in order.
    func talks() -> [[TalkLine]] {
        let all = fetch(TalkLine.self, by: [SortDescriptor(\.at)])
        return Dictionary(grouping: all, by: \.talk).values.sorted { $0[0].at > $1[0].at }
    }

    func clearTalks() { fetch(TalkLine.self).forEach(context.delete); talk = nil; save() }

    // MARK: Forgetting everything

    func eraseAll() {
        func wipe<T: PersistentModel>(_ type: T.Type) { fetch(type).forEach(context.delete) }
        wipe(MemoryLine.self); wipe(HomeMessage.self); wipe(Reminder.self); wipe(KnownPerson.self)
        wipe(PlayedMusic.self); wipe(AgentRecord.self); wipe(TalkLine.self)
        talk = nil
        save()
        loadReminders()
    }
}
