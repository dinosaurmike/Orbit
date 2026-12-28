import Foundation

/// Something the AI asked Orbit to do.
struct ToolCall {
    var id = ""
    var name: String
    var args: [String: Any] = [:]
}

/// What a tool is and what it needs, in the words the AI reads.
struct ToolSpec {
    var name: String
    var about: String
    var inputs: [String: Any] = [:]     // JSON schema properties
    var required: [String] = []
    /// The AI waits for the answer (to say what happened) rather than talking on while it's done.
    var waits = false
}

/// Everything a brain is told when a conversation opens.
struct Brief {
    var instructions = ""
    var tools: [ToolSpec] = []
    var webSearch = false
    var natural = false
}

enum BrainEvent {
    case ready
    case audio(Data)                    // 24 kHz, 16-bit mono
    case interrupted                    // you talked over it
    case heard(String)
    case said(String)
    case tools([ToolCall])
    case turnDone
    case status(String)
    case closed(String, retry: Bool, offline: Bool)
}

/// An AI Orbit can talk with. Orbit does the rest (eyes, microphone, speaker, tools, memory), so a new
/// one only has to implement this. Everything runs on the main actor; `onEvent` is called there too.
protocol Brain: AnyObject {
    var onEvent: (BrainEvent) -> Void { get set }
    /// Still working on an answer (NOVA's tools can take a while).
    var working: Bool { get }
    /// Why it can't be used yet, in words, or nil.
    var problem: String? { get }
    func open(_ brief: Brief)
    /// 50 ms of your voice: 16 kHz, 16-bit mono.
    func hear(_ samples: [Int16])
    /// Something to react to, as if typed.
    func tell(_ text: String)
    /// A picture for the conversation. Always followed by `answer` to the look that asked for it.
    func show(_ jpeg: Data, caption: String)
    func answer(_ call: ToolCall, _ result: String, silent: Bool)
    func hush()
    func close()
}
