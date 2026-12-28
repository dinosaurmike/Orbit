# How it's built

```mermaid
flowchart TB
  UI["UI · Face<br/>SwiftUI, Canvas"] --> C["App/Companion<br/>decides what Orbit does"]
  C --> T["Talk<br/>Conversation, Toolbox, Prompts"]
  T --> B{{"Brain"}}
  B --> G["GeminiLive"]
  B --> TB["TextBrain<br/>iPhone listens and speaks"]
  TB --> N["TextAI: Claude, ChatGPT,<br/>NVIDIA, Ollama, NOVA"]
  C --> A["Audio<br/>AudioHub, WakeEar, SpeechEar, Radio"]
  C --> V["Vision<br/>Camera, FaceWatcher, People, HandShape"]
  C --> K["Neck<br/>Neck (where), NeckLink (Bluetooth)"]
  C --> L["Life<br/>MemoryStore, Weather, Calendar, Music"]
  C --> X["Agents<br/>DeskLink, Webhook, AgentNews, Peers"]
```

| Folder | What it holds |
|---|---|
| `App` | `Companion`: the one place that joins senses, moods, conversation, neck and news |
| `Face` | `Expressions` (moves as data, read by eyes and neck), `FaceEngine` (motion), `EyeDrawing`, `FaceView` |
| `Audio` | One `AVAudioEngine` for microphone, voice, sounds and music; wake word; on-device speech |
| `Vision` | Camera frames → where you are, who you are, what your hand says |
| `Talk` | The `Brain` protocol, its two versions, the tools and the words the AI is given |
| `Neck` | Where the head points (limits, easing, calibration) and the Bluetooth link |
| `Life` | SwiftData memory, reminders, weather, calendar, hobby, music |
| `Agents` | Orbit Desk, the webhook, the news queue, other Orbits |
| `Core` | Settings, Keychain, heat, battery, brightness |
| `UI` | Settings, set-up |

**Another AI engine.** If it reads and writes, see [PROVIDERS.md](PROVIDERS.md). If it hears and speaks, implement `Brain` (`Talk/Brain.swift`: open, hear, tell, show, answer, hush, close,
and one stream of events) and add it to `ProviderKind`. Eyes, tools, memory and interrupting come for free.

**Threads.** Everything is on the main actor by default. Only the microphone, camera, Vision and Core ML work on
their own queues, in types marked `nonisolated`, and pass finished results over.

**Interrupting.** iOS voice processing removes Orbit's own voice from the microphone. Gemini notices by itself that
you started talking; with the text AIs, Orbit does. Queued speech is dropped at once.

**News from agents** goes through one queue (`AgentNews`): repeats are dropped, "needs you" comes before failures, and
those before finished work. It is stored on the iPhone, so it survives a restart and waits until you're back.

**Private data.** Keys: Keychain, this device only. Memories and face numbers: SwiftData, kept out of backups, with
delete buttons in Settings › Privacy. Camera pictures and wake word sound stay in memory and are thrown away.
