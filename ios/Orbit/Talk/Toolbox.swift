import Foundation

/// Everything the AI can ask Orbit to do, and what happens when it does. The descriptions come from the
/// Android app, where they were tuned against real conversations.
final class Toolbox {
    private unowned let orbit: Companion
    /// Memory notes as numbered for this conversation, so "forget number 3" means the right one.
    private var notes: [MemoryLine] = []

    init(_ orbit: Companion) { self.orbit = orbit }

    private var settings: Settings { orbit.settings }
    private var memory: MemoryStore { orbit.memory }

    var canSeeScreens: Bool { settings.screenLookOn && (orbit.desk.canShowScreen || settings.neckOn) }

    func brief(wokenByName: Bool) -> Brief {
        notes = settings.memoryOn ? memory.lines(.note) : []
        let search = settings.webSearch && (orbit.textAI?.searches ?? true)
        let situation = Prompts.Situation(wokenByName: wokenByName, webSearch: search, canSeeScreens: canSeeScreens,
                                          notes: notes.map(MemoryStore.dated), extra: orbit.background())
        return Brief(instructions: Prompts.instructions(settings, memory, situation), tools: specs(), webSearch: search, natural: settings.naturalTalk)
    }

    // MARK: What there is

    private static func text(_ about: String, _ options: [String] = []) -> [String: Any] {
        var out: [String: Any] = ["type": "string", "description": about]
        if !options.isEmpty { out["enum"] = options }
        return out
    }
    private static func number(_ about: String) -> [String: Any] { ["type": "number", "description": about] }

    func specs() -> [ToolSpec] {
        typealias T = Toolbox
        var all: [ToolSpec] = []
        func add(_ name: String, _ about: String, _ inputs: [String: Any] = [:], required: [String]? = nil, waits: Bool = false) {
            all.append(ToolSpec(name: name, about: about, inputs: inputs, required: required ?? inputs.keys.sorted(), waits: waits))
        }
        if settings.expressions {
            add("express", "Show a feeling or gesture with your eyes. Silent: never say the expression's name out loud.",
                ["expression": T.text("Which one", Moves.forConversation)])
        }
        add("check_view", "Whether you can see the person right now (from your face tracking; no photo is taken). Use it before saying you can or "
            + "can't see them (\"can you see me?\", \"am I in view?\"). Never guess. To see what's actually there, use look.", waits: true)
        add("leave_message", "Save a message for someone, when asked (\"tell Sarah dinner's ready\", \"let Tom know I'll be late\"). You'll pass it on "
            + "when you see them or they ask. Confirm in a few words.",
            ["to": T.text("Who it's for (their name)."), "message": T.text("The message, in their words."), "from": T.text("Who it's from, if you know.")],
            required: ["to", "message"], waits: true)
        add("get_messages", "Collect the messages waiting for someone, when they're talking to you (they say who they are, or ask \"any messages for me?\"). "
            + "Then pass them on naturally.", ["name": T.text("Their name.")], waits: true)
        if settings.memoryOn {
            if settings.diaryOn {
                add("search_diary", "Look through your diary of past conversations for older ones (the newest are already in your instructions), e.g. \"what did "
                    + "we talk about in October?\", \"when did I mention the trip?\".", ["words": T.text("A few words to look for, or a month like \"2026-10\".")], waits: true)
            }
            add("remember", "Save a short note about the person to remember in future conversations.", ["note": T.text("The note, e.g. \"Has a dog called Biscuit\".")])
            add("forget", "Delete one of your remembered notes.", ["number": ["type": "integer", "description": "The note's number from your list of memories."]])
            add("set_user_name", "Save the person's name.", ["name": T.text("What they like to be called.")])
        }
        if settings.innerLifeOn {
            add("set_hobby", "Take up a new hobby when the person suggests one or asks you to, or when you decide in conversation to switch. You'll do a little "
                + "homework on it each day.", ["hobby": T.text("The new hobby, e.g. \"learning about volcanoes\".")])
        }
        if settings.vision {
            add("look", "Take one photo with your camera (you face the person) and look at it. Use it only when they ask you to look or see something: what they're "
                + "holding, how they look, what's around them, what's on their desk. Say a quick \"let me see\" as you call it; describe only what the photo shows.",
                ["where": T.text("\"ahead\" (default) to look at them or what they hold up; \"down\" to look at the desk or something lying in front of you.", ["ahead", "down"])],
                required: [], waits: true)
        }
        if canSeeScreens {
            add("look_at_screen", "Take one picture of the person's computer screen and look at it. Use it only when they ask you to look at their screen or something on "
                + "it: \"what do you think of this?\", \"help me with this error\", \"check my email\". Say a quick \"let me take a look\" as you call it; describe only what the picture shows.", waits: true)
        }
        add("get_weather", "Get the weather where they live, for the day they ask about (up to 7 days ahead). The eyes show exactly that day while you talk. Use for any weather "
            + "question (\"what's it like out?\", \"will it rain later?\", \"do I need a coat tomorrow?\", \"what about Saturday?\"). Call it once per question, for the day they mean, "
            + "and say the answer once. Talk only about that day.",
            ["when": T.text("\"now\" (also for today and the next hours), \"tomorrow\", a day of the week in English (\"saturday\"), a date (\"2026-11-01\"), or \"week\" for the coming days in general. This weekend = \"saturday\".")], waits: true)
        add("set_location", "Save the town or city they live in (for the weather), when they tell you. Include the state or country if they say it.",
            ["town": T.text("e.g. \"Portland, Maine\".")], waits: true)
        if settings.peersOn {
            add("talk_to_orbit", "Start a short, playful 2-to-4 turn chat with another Orbit on the same Wi-Fi (when they say \"talk to the other Orbit\", \"say hi to Orby\", or \"chat with each other\").",
                ["topic": T.text("Optional short topic or greeting (or empty).")], required: [], waits: true)
        }
        add("play_music", "Play a specific song, artist, album or playlist from their music library (\"put on Taylor Swift\", \"play my running playlist\"). For a genre or mood with no "
            + "particular artist, use play_radio instead. Turn what they want into a short search.", ["query": T.text("What to search for, e.g. \"Shake It Off\".")], waits: true)
        add("music", "Control the music that's playing when they ask: pause, resume, next, previous, louder, quieter, or like (they like this song). Pause straight away if they say stop, "
            + "quiet, or something important is happening.", ["action": T.text("What to do", ["pause", "resume", "next", "previous", "louder", "quieter", "like"])], waits: true)
        add("play_radio", "Play internet radio for a genre, mood or station (\"play some jazz\", \"something to focus to\", \"lofi\", \"80s\", \"BBC Radio 4\"). Works with no account or app. "
            + "It can't pick specific songs.", ["what": T.text("A genre, mood or station name.")], waits: true)
        add("play_sounds", "Play a soundscape you make yourself, no internet needed: rain, storm, ocean, wind, fire, brown noise, pink noise, or ambient (soft chords). For sleep, focus or calm.",
            ["kind": T.text("Which one", Soundscape.names)], waits: true)
        add("now_playing", "Find out what music is playing (\"who's this?\", \"what song is this?\").", waits: true)
        add("music_sleep_timer", "Fade the music out and stop it after some minutes (\"stop the music in 30 minutes\"). 0 cancels.", ["minutes": T.number("How many minutes.")], waits: true)
        add("set_reminder", "Set a reminder or timer when the person asks (\"remind me in 20 minutes to…\", \"set a 5 minute timer\", \"remind me at 3 pm…\"). Give either in_minutes or at.",
            ["what": T.text("What it's for, e.g. \"check the oven\" or \"5 minute timer\"."), "in_minutes": T.number("How many minutes from now."),
             "at": T.text("A clock time, 24-hour \"HH:MM\" (next time it comes round).")], required: ["what"], waits: true)
        add("cancel_reminder", "Cancel a reminder or timer when the person asks.", ["what": T.text("Words from the reminder to cancel, or \"all\".")], waits: true)
        add("go_to_sleep", "Go to sleep when the person asks you to or says goodnight (eyes closed, microphone off; you wake up by yourself when you see them come back). Say a short goodnight first.")
        add("privacy_mode", "Go into privacy mode, with the camera and microphone fully off until they double-tap you, when they ask for privacy or to stop watching and listening. "
            + "Say a short, understanding goodbye first.")
        add("end_conversation", "Stop listening when the person says goodbye or that they're done talking. Say a short goodbye first.")
        add("change_volume", "Make your voice louder or quieter when asked.", ["direction": T.text("\"up\" for louder or \"down\" for quieter.", ["up", "down"])])
        add("set_greeting", "Turn on or off saying hello when the person sits down after being away, when they ask you to start or stop doing that.",
            ["on": ["type": "boolean", "description": "true to greet them, false to stop."]])
        add("start_focus", "Start a focus session when they want to concentrate (\"help me focus for 25 minutes\"): you go calm and quiet, a ring drains around your eye, and you celebrate when "
            + "it ends. Default 25 minutes.", ["minutes": T.number("How long, in minutes.")])
        add("stop_focus", "End the focus session early when they ask.")
        add("log_moment", "Note a little moment worth remembering from today (something they did, finished, shared or celebrated), so you can recap the week if they ask \"what did we do this "
            + "week?\". Short, one line. Never mention the tool.", ["note": T.text("The moment, e.g. \"Mike finished the cradle design\".")])
        if settings.peopleOn {
            add("meet_person", "Learn someone's face so you'll know them next time, when they introduce themselves or someone (\"this is Sarah\"). They should be in front of you.",
                ["name": T.text("Their name.")])
        }
        add("set_birthday", "Save the person's birthday when they tell you.", ["month": ["type": "integer"], "day": ["type": "integer"]])
        if settings.neckOn {
            add("turn_head", "Turn your head when they ask you to look somewhere: \"look to your left\", \"look up a bit\", \"turn right\", \"look over there by the window\" (if you don't know "
                + "which way, ask). Left and right are as THEY see you: \"your left\" is THEIR right. You hold the pose about 30 seconds, then go back to watching them; \"look at me\" / \"face me\" "
                + "= direction me (if you can't see them, you look for them first). If they want you to see or describe what's there, call look afterwards.",
                ["direction": T.text("Which way", ["left", "right", "up", "down", "me"]),
                 "amount": T.text("little ≈ 10°, more ≈ 25° (default), far = as far as you can", ["little", "more", "far"])], required: ["direction"], waits: true)
            if settings.screenLookOn {
                add("find_screen", "Look around for the person's computer screen, when they ask you to find it (or you need to and haven't yet). It takes about a minute; say you'll have a look, "
                    + "and you'll be told when you've found it.")
                add("aim_screen", "Turn your head a little while they guide you onto their computer screen: \"a bit left\", \"more right\", \"up\", \"down\". Left and right are as THEY see you."
                    + (settings.screenBackCamera ? " You look at the screen with the camera on the BACK of your head, so they're steering where the back of your head points: pass on the direction exactly as they say it." : ""),
                    ["direction": T.text("Which way", ["left", "right", "up", "down"]), "amount": T.text("How far", ["little", "more"])], required: ["direction"])
                add("save_screen_spot", "Remember where their screen is, when they say you're pointing at it (\"perfect\", \"that's it\").")
            }
        }
        return all
    }

    // MARK: Doing it

    func run(_ calls: [ToolCall], _ brain: any Brain) {
        for call in calls {
            Task {
                let result = await run(call, brain)
                // nil: nothing to say about it, so the AI just carries on talking
                brain.answer(call, result ?? "ok", silent: result == nil)
            }
        }
    }

    private func run(_ call: ToolCall, _ brain: any Brain) async -> String? {
        let args = call.args
        switch call.name {
        case "express":
            let wanted = args.string("expression")
            if Moves.forConversation.contains(wanted) { orbit.show(wanted) }
        case "check_view": return orbit.neck.whereAreThey()
        case "leave_message":
            let to = args.string("to"), text = args.string("message"), from = args.string("from")
            guard !to.isEmpty, !text.isEmpty else { return "Ask who it's for and what to say." }
            memory.leaveMessage(to: to, from: !from.isEmpty ? from : settings.userName.isEmpty ? "someone" : settings.userName, text: text)
            return "Saved. You'll tell \(to) when you see them or they ask."
        case "get_messages":
            let list = memory.takeMessages(for: args.string("name"))
            return list.isEmpty ? "No messages for them." : "Pass these on now, naturally (who from, roughly when): "
                + list.map { "From \($0.from) (\(Self.ago($0.at))): \"\($0.text)\"." }.joined(separator: " ")
        case "search_diary": return memory.searchDiary(args.string("words"))
        case "remember": if settings.memoryOn { memory.add(.note, args.string("note")) }
        case "forget":
            guard let n = args.number("number"), let line = notes[safe: Int(n) - 1], line.modelContext != nil else { return "There's no note with that number." }
            memory.remove(line)
        case "set_user_name": if !args.string("name").isEmpty { settings.userName = args.string("name") }
        case "set_hobby": if !args.string("hobby").isEmpty { settings.hobby = args.string("hobby") }
        case "log_moment": memory.add(.moment, args.string("note"))
        case "set_birthday":
            guard let month = args.number("month").map({ Int($0) }), let day = args.number("day").map({ Int($0) }), (1...12).contains(month), (1...31).contains(day) else { return "That isn't a date. Ask again." }
            settings.birthday = String(format: "%02d-%02d", month, day)
        case "look": return await look(brain, down: args.string("where") == "down")
        case "look_at_screen": return await lookAtScreen(brain)
        case "get_weather": return await orbit.weather.report(args.string("when"))
        case "set_location": return await orbit.weather.setTown(args.string("town"))
        case "talk_to_orbit": return orbit.talkToPeer(args.string("topic"))
        case "play_music", "play_radio", "play_sounds", "music", "now_playing", "music_sleep_timer":
            return await orbit.music(call.name, args) + " (Reply in a couple of words at most, or not at all.)"
        case "set_reminder": return Self.setReminder(args, memory)
        case "cancel_reminder": return Self.cancelReminder(args.string("what"), memory)
        case "go_to_sleep": orbit.afterSpeaking { $0.sleep() }
        case "privacy_mode": orbit.afterSpeaking { $0.sleep(private: true) }
        case "end_conversation": orbit.afterSpeaking { $0.talk.stop() }
        case "change_volume":
            settings.voiceVolume = (settings.voiceVolume + (args.string("direction") == "down" ? -0.25 : 0.25)).clamped(to: 0.25...1.5)
        case "set_greeting": settings.greet = args.bool("on") ?? true
        case "start_focus": orbit.startFocus(minutes: args.number("minutes") ?? 25)
        case "stop_focus": orbit.stopFocus()
        case "meet_person": orbit.people.meet(args.string("name"))
        case "turn_head":
            guard orbit.neckLink.state == .connected else { return "Your neck isn't connected right now, so you can't turn. Say so briefly." }
            let direction = args.string("direction"), amount = args.string("amount")
            orbit.neck.turn(direction, amount: amount.isEmpty ? "more" : amount)
            // Answered once the head has got there, so a "look" right after sees the new view
            try? await Task.sleep(for: .seconds(1.2))
            guard direction == "me" else { return "Done, you're looking to their \(direction). Say a word at most." }
            for _ in 0..<32 where !orbit.sight.seesFace() { try? await Task.sleep(for: .milliseconds(250)) }
            return orbit.sight.seesFace() ? "You found them: you're facing them now."
                : "You looked around but can't see them. Say so, and ask them to step in front of you or say where they are."
        case "find_screen": orbit.findScreen()
        case "aim_screen": orbit.aimScreen(args.string("direction"), more: args.string("amount") == "more")
        case "save_screen_spot": orbit.neck.manualAim = nil; orbit.show("happy")
        default: return "There's no such tool."
        }
        return nil
    }

    static func ago(_ at: Date, now: Date = .now) -> String {
        let minutes = Int(now.timeIntervalSince(at) / 60)
        switch minutes {
        case ..<2: return "just now"
        case ..<60: return "\(minutes) minutes ago"
        case ..<1440: return "\(minutes / 60) hours ago"
        default: return "\(minutes / 1440) days ago"
        }
    }

    static func setReminder(_ args: [String: Any], _ memory: MemoryStore, now: Date = .now) -> String {
        let what = args.string("what").isEmpty ? "Timer" : args.string("what")
        var due: Date
        if let minutes = args.number("in_minutes") {
            due = now.addingTimeInterval(minutes * 60)
        } else {
            let at = args.string("at")
            guard !at.isEmpty else { return "No time given. Ask them when." }
            let parts = at.split(separator: ":").compactMap { Int($0) }
            guard parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]),
                  let next = Calendar.current.nextDate(after: now, matching: DateComponents(hour: parts[0], minute: parts[1], second: 0), matchingPolicy: .nextTime) else {
                return "Couldn't understand the time. Ask them again."
            }
            due = next
        }
        guard due > now else { return "That time is now or already past. Ask them again." }
        memory.addReminder(at: due, what, now: now)
        return "Set: \"\(what)\" at \(due.formatted(.dateTime.weekday(.wide).hour().minute())). Confirm it briefly."
    }

    static func cancelReminder(_ words: String, _ memory: MemoryStore) -> String {
        let wanted = words.lowercased()
        let gone = memory.reminders.filter { wanted == "all" || $0.what.lowercased().contains(wanted) }.map(\.what)
        guard !gone.isEmpty else {
            let pending = memory.reminders.map(\.what).joined(separator: ", ")
            return "No reminder matched. Pending: \(pending.isEmpty ? "none" : pending)"
        }
        memory.removeReminders { wanted == "all" || $0.what.lowercased().contains(wanted) }
        return "Cancelled: \(gone.joined(separator: ", "))."
    }

    // MARK: Looking

    private func look(_ brain: any Brain, down: Bool) async -> String {
        let tilts = down && settings.neckOn && orbit.neckLink.state == .connected
        // The eyes widen (or look down): a visible sign it's taking a photo
        orbit.show(down ? "looking_down" : "looking", down ? 4000 : nil)
        if tilts { try? await Task.sleep(for: .seconds(1.2)) }
        let view = tilts ? "with your head tilted down toward their desk"
            : down ? "straight ahead (you have no neck to tilt down, so the desk may not be in it)" : "straight ahead, at them"
        guard let photo = await orbit.photo(back: false, maxSide: 1600) else {
            return "You couldn't take a photo: your camera isn't available right now. Tell them you can't see right now. Don't describe anything."
        }
        memory.note(.photo, "Looked \(view) (\(photo.count / 1024) KB)")
        brain.show(photo, caption: "This is the photo you just took with your camera, \(view).")
        return "The photo you just took (\(view)) is in the conversation just above. \(Prompts.photo)"
            + (down && !tilts ? " If their desk isn't in the photo, tell them you can't see it from here and offer to look if they hold things up to you." : "")
    }

    /// With Orbit Desk if it's set up, otherwise by turning the head to the screen and taking a photo.
    private func lookAtScreen(_ brain: any Brain) async -> String {
        if orbit.desk.canShowScreen {
            orbit.show(settings.deskOnLeft ? "looking_screen_left" : "looking_screen_right", 3000)
            do {
                let picture = try await orbit.desk.screenshot()
                memory.note(.photo, "Looked at the screen (\(picture.count / 1024) KB)")
                brain.show(picture, caption: "This is a screenshot of their computer screen, just taken.")
                return "The screenshot of their screen is in the conversation just above. \(Prompts.photo)"
            } catch {
                return "You couldn't see the screen: \(error.localizedDescription). Tell them briefly. Don't describe anything."
            }
        }
        guard settings.neckOn, orbit.neckLink.state == .connected else {
            return "You can't look at the screen right now: your neck isn't connected, so you can't turn to the screen. Tell them briefly."
        }
        guard settings.screenSpotSet else {
            return "You can't look at the screen right now: you don't know where their screen is yet; offer to look for it (find_screen). Tell them briefly."
        }
        let back = settings.screenSpotBack, camera = back ? "the camera on the back of your head" : "your camera"
        orbit.show("looking_screen", back ? 6500 : 4500)
        try? await Task.sleep(for: .seconds(1.5))
        guard let photo = await orbit.photo(back: back, maxSide: 2048) else {
            return "You couldn't take a photo: your camera isn't available right now. Tell them you can't see the screen right now. Don't describe anything."
        }
        brain.show(photo, caption: "This is the photo of their computer screen you just took with \(camera).")
        return "The photo of their screen (taken with \(camera), at an angle) is in the conversation just above. \(Prompts.photo) Small text at an angle is often "
            + "unreadable: if you can't read something for certain, say so and ask them to zoom in or read it out. If the photo doesn't show a screen at all, tell them, and offer to find "
            + "their screen again (find_screen)."
    }
}
