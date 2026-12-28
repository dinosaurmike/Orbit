# Android and iOS side by side

✅ same · 🔁 same purpose, done the iOS way · ◐ part of it · ❌ not possible or left out

| Feature | Android | iOS | iOS |
|---|---|---|---|
| Holographic and classic eyes, moods, expressions, idle moves | Compose Canvas | SwiftUI Canvas, same drawing and the same moves as data | ✅ |
| Shareable looks (text code) | yes | the same codes work on both | ✅ |
| Weather, timer ring, edge glow, burn-in protection, seasonal extras | yes | yes | ✅ |
| Face following | ML Kit | Apple Vision | 🔁 |
| Recognising the household | MediaPipe | Vision feature prints; numbers only, on the iPhone, deletable | 🔁 needs tuning on a device |
| Gestures 👍 👎 ✌ 🤟 ✋ 🤫 👋 | MediaPipe | Vision hand pose | 🔁 |
| Talking and interrupting | Gemini Live | Gemini Live, Claude, ChatGPT, NVIDIA, Ollama or NOVA; echo cancelling by iOS voice processing | ✅ |
| "Orbit" / "Orby" wake word, trained to your voice | ONNX Runtime | the same networks as Core ML | ✅ |
| Your own wake phrase | Vosk | Apple speech recognition, on the iPhone only | 🔁 |
| The AI's tools (expressions, memory, reminders, look, screen, …) | yes | every tool found in the Android app | ✅ |
| Memory, diary, household messages, conversation log | files | SwiftData, not in any backup, can be wiped | 🔁 |
| Keys | Android Keystore | Keychain, this device only | 🔁 |
| Timers, reminders, focus | yes | yes, while Orbit is open | ◐ |
| Weather | Open-Meteo | Open-Meteo | ✅ |
| Calendar | CalendarContract | EventKit (iOS asks first) | 🔁 |
| Photos: "what am I holding?", "look at my screen" | front and back camera | the same, one photo, only when asked | ✅ |
| Radio and soundscapes, bobbing to the beat | yes | yes | ✅ |
| Music apps | nearly any, through media sessions | Apple's Music app: library, play, pause, skip | ◐ |
| Volume | system volume | Orbit's own volume | ◐ |
| Neck: find, follow, gestures, calibrate, by hand, limits, reconnect | BLE | Core Bluetooth, same protocol | ✅ needs hardware to confirm |
| Neck firmware update over Bluetooth | yes | yes, the same firmware file | ✅ needs hardware to confirm |
| Orbit Desk: pairing, agent news, screenshots | yes | yes, Orbit Desk is unchanged | ✅ |
| Finding Orbit Desk by itself | broadcast | asks each address in the home network | 🔁 |
| News straight from scripts and Hermes | no | webhook on the iPhone | new |
| NOVA, ElevenLabs voices, daily briefing | no | yes | new |
| Orbit-to-Orbit chats | yes | yes, off at first | 🔁 |
| Sleep, privacy sleep, dozing | yes | yes | ✅ |
| Heat and battery | temperature in °C | iOS says only fine, warm or hot | ◐ |
| Smart brightness, screen stays on | yes | yes | ✅ |
| Start when the phone turns on, stay pinned | yes | Guided Access; no start by itself | ◐ |
| App updates from GitHub | yes | through Xcode (or TestFlight later) | ❌ |
| Voice direction test, dormant Spotify code | test / no UI | left out | ❌ |
| Crash report screen | yes | iOS keeps crash logs (Settings › Privacy › Analytics) | ❌ |

## What iOS doesn't allow

These are Apple's rules, not missing work, and Orbit doesn't try to get around them.

* **Orbit works while it is on the screen.** In the background iOS stops the camera, the wake word, the neck, the
  webhook and reminders. Everything reconnects when you come back.
* **No start after a restart**, and no app can lock itself on screen. Guided Access does the second;
  a supervised iPhone can use Single App Mode.
* **The orange or green dot** is always there while the microphone or camera is on.
* **Other music apps can't be seen or steered**, and no app may set the system volume.
* **No broadcast on the network** without a special permission from Apple. Orbit asks each of the 254
  addresses around it instead, so larger networks may need the address typed in.
* **Speech recognition on the device** needs the language's dictation files (Settings › General › Keyboard).
* **Screen brightness** can go down to the iPhone's own minimum; the always-on display isn't open to apps.
