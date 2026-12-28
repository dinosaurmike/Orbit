<p align="center">
  <img src="docs/readme/hero.webp" alt="Orbit: the AI desk companion, now native on iPhone" width="100%">
</p>

<p align="center">
  <a href="https://www.swift.org/"><img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white"></a>
  <a href="ios/README.md"><img alt="iOS 18 or newer" src="https://img.shields.io/badge/iOS-18%2B-000000?logo=apple&logoColor=white"></a>
  <a href="#orbit-on-android"><img alt="Android 9 or newer" src="https://img.shields.io/badge/Android-9%2B-3DDC84?logo=android&logoColor=white"></a>
  <a href="ios/docs/PROVIDERS.md"><img alt="Six AIs to choose from" src="https://img.shields.io/badge/AIs-6-00B8D4"></a>
  <a href="neck/NECK_SETUP.md"><img alt="ESP32 neck, optional" src="https://img.shields.io/badge/ESP32-neck%20(optional)-E7352C?logo=espressif&logoColor=white"></a>
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-FF2BD6.svg"></a>
</p>

<p align="center">
  <a href="#quick-start"><b>Install on iPhone</b></a>
  &nbsp;·&nbsp;
  <a href="#orbit-on-android"><b>Android app</b></a>
  &nbsp;·&nbsp;
  <a href="https://youtu.be/iJuS2ayV5mY"><b>Watch the original</b></a>
  &nbsp;·&nbsp;
  <a href="docs/BUILD_YOUR_OWN.md"><b>Build your own</b></a>
</p>

<br>

Most assistants live in a window you have to open. Orbit sits on your desk.
It watches you when you're there, gets up to its own little things when you're
not, and when you talk to it, it talks back.

**Orbit is a pair of glowing eyes on a phone**, with a memory, moods and a hobby.
This repository adds a native iPhone version, written in Swift and SwiftUI with
no third-party packages, next to the original Android app by
[Mike Warren](https://github.com/dinosaurmike). You choose the AI and bring your
own key or account. There is no Orbit server in between.

<p align="center">
  <img src="docs/readme/tour.webp" alt="Orbit's eyes following you, listening, thinking, talking, smiling, winking, showing the weather, counting down a timer, glowing blue for a coding agent and falling asleep" width="100%">
</p>

## Quick start

You need a Mac with Xcode 26 or newer, an Apple developer account, and an iPhone
with iOS 18 or newer and Developer Mode switched on.

```bash
git clone https://github.com/darkooom/Orbit-iOS.git
cd Orbit-iOS/ios
open Orbit.xcodeproj
```

Choose your own signing team, pick your iPhone and press <kbd>▶</kbd>. A short set-up asks for the AI,
the microphone, the camera and your name; every step can be skipped. Signing and
installing from the terminal are explained in the [iOS guide](ios/README.md).

| On the eyes | What happens |
| --- | --- |
| Tap | Talk, or stop |
| Double tap | Sleep, or wake |
| Press and hold | Settings |
| Swipe across | Next or previous song while music plays; otherwise a stroke |

## What's inside

<table>
  <tr>
    <td width="50%" valign="top">
      <b>Eyes that feel alive</b><br>
      Holographic rings drawn in code. They follow your face, blink, daydream, sneeze, smile back and fall asleep.
    </td>
    <td width="50%" valign="top">
      <b>The AI you already have</b><br>
      Gemini Live, Claude, ChatGPT, NVIDIA, Ollama or your own NOVA server. Switch in the settings, no rebuild.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>A voice you like</b><br>
      Gemini speaks for itself. The others speak through ElevenLabs, or the iPhone's own voice when there is no key.
    </td>
    <td valign="top">
      <b>Senses that stay on the phone</b><br>
      Face tracking, household faces, hand signs and the "Orbit" wake word run on the iPhone with Vision and Core ML.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>News from your coding agents</b><br>
      Claude Code, Codex, Cursor or any script can tell Orbit it is done or needs you, through <a href="desk/README.md">Orbit Desk</a> or a webhook.
    </td>
    <td valign="top">
      <b>A body, if you want one</b><br>
      Two servos and an ESP32 turn the phone towards you over Bluetooth. Everything else works without it.
    </td>
  </tr>
</table>

## Meet Orbit

### It says a lot without words

These pictures are drawn by the app's own code, with the scan lines switched off.

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/listening.webp" alt="Two large round eyes, wide open" width="100%">
      <p align="center"><b>Listening</b><br><sub>The eyes open up and move with your voice</sub></p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/thinking.webp" alt="Narrowed eyes looking up to the side" width="100%">
      <p align="center"><b>Thinking</b><br><sub>Looks away, with a small comet in the corner</sub></p>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <img src="docs/readme/love.webp" alt="Both eyes as happy arches" width="100%">
      <p align="center"><b>Happy</b><br><sub>The AI picks expressions while it talks</sub></p>
    </td>
    <td valign="top">
      <img src="docs/readme/curious.webp" alt="One eye higher and larger than the other" width="100%">
      <p align="center"><b>Curious</b><br><sub>Head tilted, one eye bigger than the other</sub></p>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <img src="docs/readme/weather.webp" alt="A rain cloud in one eye, 14 degrees with high and low in the other" width="100%">
      <p align="center"><b>Weather</b><br><sub>Ask, and the forecast fills the eyes</sub></p>
    </td>
    <td valign="top">
      <img src="docs/readme/timer.webp" alt="A ring draining around one eye and a green glow around the screen" width="100%">
      <p align="center"><b>Timers</b><br><sub>A ring drains around one eye, the edge glows green</sub></p>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <img src="docs/readme/agent.webp" alt="Round eyes with a blue glow around the screen" width="100%">
      <p align="center"><b>An agent needs you</b><br><sub>A blue edge until Orbit has told you</sub></p>
    </td>
    <td valign="top">
      <img src="docs/readme/asleep.webp" alt="Closed eyes with floating Zs" width="100%">
      <p align="center"><b>Asleep</b><br><sub>Dims and drifts, to spare the screen</sub></p>
    </td>
  </tr>
</table>

### Settings made for a phone lying sideways

Pages on the left, the chosen one on the right, in English and German.

<p align="center">
  <img src="docs/readme/settings.webp" alt="Four settings pages on iPhones: choosing the AI, the look of the eyes, privacy, and Orbit's character" width="100%">
</p>

## Bring your own AI

| AI | What you need | Web search |
| --- | --- | --- |
| **Gemini Live** | A [Gemini key](https://aistudio.google.com/apikey); hears and speaks by itself | Yes |
| **Claude** | A key from the [Claude Console](https://platform.claude.com/settings/keys) | Yes |
| **ChatGPT** | Your ChatGPT account, no key (OpenAI's sign-in is still a preview) | Yes |
| **NVIDIA** | A key from [build.nvidia.com](https://build.nvidia.com/settings/api-keys) | No |
| **Ollama** | The address of your computer, or an Ollama cloud key | No |
| **NOVA** | Your own Hermes server | Its own tools |

With every AI but Gemini, the iPhone turns your speech into text and speaks the
answer. Default models, plan credit and Ollama on a Mac are covered in
[The AIs](ios/docs/PROVIDERS.md); your own server is covered in [NOVA](ios/docs/NOVA.md).

## How it works

```mermaid
flowchart LR
    P["Phone<br/>eyes · face tracking<br/>wake word · memory"] <--> AI["The AI you chose"]
    P -- "text" --> V["ElevenLabs<br/>optional"]
    P -- "Bluetooth" --> N["ESP32 neck<br/>optional"]
    A["Coding agents<br/>and scripts"] --> D["Orbit Desk<br/>on your computer"]
    D <-- "home network" --> P
    A -- "webhook, iPhone only" --> P
```

Eyes, tools, memory and interrupting don't know which AI is talking. A new one
that reads and writes text implements two small protocols; the
[architecture](ios/docs/ARCHITECTURE.md) shows where.

## Privacy

- **Keys and sign-ins** stay in the iPhone's Keychain, on that device only. None are in this repository.
- **Faces and the wake word** are recognised on the phone. Those camera pictures and sounds are never stored or sent.
- **Photos** go to your AI when you ask Orbit to look, or once a day if you switch on the daily glance.
- **Conversations** go to the AI you chose. If you use ElevenLabs, the answers go there to be spoken.
- **Weather** comes from Open-Meteo, which is asked about the town you set.
- **Memories** stay on the phone, out of backups, and can be deleted in the settings.

The Android app's details are in [docs/PRIVACY.md](docs/PRIVACY.md).

## Where the iPhone version stands

It is young. Unit and integration tests pass, using stand-in servers for the AIs, and
the app installs and starts on an iPhone 16.

- [x] Eyes, settings, memory, tools and all six AI connections built and tested by machine
- [x] Signed build installed and started on a real iPhone
- [ ] Conversations with real keys, a real ChatGPT sign-in and a real ElevenLabs voice
- [ ] Camera, wake word across a room, echo and heat on a real iPhone
- [ ] The neck and its firmware update with real hardware

The full list is in [Tested, and still to test](ios/docs/TESTING.md).

<details>
<summary><b>What iOS doesn't allow</b></summary>

<br>

- Orbit works while it is on the screen. In the background, iOS stops the camera, the wake word and the neck.
- It can't start by itself after a restart. Guided Access keeps it on the screen.
- It can steer Apple's Music app, but no other music app, and it can't change the system volume.

Everything side by side: [Android and iOS](ios/docs/FEATURE_MATRIX.md).

</details>

## Orbit on Android

The original, and the more complete of the two. An old phone with Android 9 or
newer is perfect.

1. Download the latest `.apk` from the [original project's releases](https://github.com/dinosaurmike/Orbit/releases/latest) and open it on the phone.
2. Allow the camera and microphone.
3. Follow the welcome set-up; it helps you get a free [Gemini key](https://aistudio.google.com/apikey).

Everything it can do, and how it works inside: [Orbit on Android](docs/ANDROID.md).

<details>
<summary><b>Build it from source</b></summary>

<br>

Open this folder in Android Studio and press **Run**. For testing you can put
`GEMINI_API_KEY=your_key` in `local.properties`; it is only built into debug
builds. Never commit that file.

```bash
./gradlew testDebugUnitTest
```

If you change what Orbit is told, the [behaviour bench](tools/behavior/README.md)
runs its instructions against Gemini and reports pass rates.

</details>

## Project structure

```text
ios/                 The iPhone app
├── Orbit/           Face, Audio, Vision, Talk, Neck, Life, Agents, UI
├── OrbitTests/      Unit and integration tests
└── docs/            Architecture, AIs, NOVA, feature matrix, testing
app/                 The Android app (Kotlin, Jetpack Compose)
desk/                Orbit Desk: agent news and screenshots from your computer
neck/                ESP32 firmware, parts and wiring
tools/               Wake word training, behaviour bench, releases
docs/                Build guide, neck protocol, privacy
```

| Command, in `ios/` | What it does |
| --- | --- |
| `xcodegen` | Rebuild the Xcode project after adding files |
| `Tools/install_on_iphone.sh` | List your iPhones; with a UDID: build, sign, install and open |
| `Tools/integration_tests.sh "iPhone 17"` | Test against Orbit Desk and stand-in AI servers |

## Contributing

Add an expression, a sound, an AI or a whole new body: start with
[CONTRIBUTING.md](CONTRIBUTING.md) and the [neck protocol](docs/NECK_PROTOCOL.md).
Please report vulnerabilities as described in [SECURITY.md](SECURITY.md), not in a public issue.

## Credits and license

Orbit was created by **Mike Warren** ([@dinosaurmike](https://github.com/dinosaurmike)) and
everyone who contributes to [the original project](https://github.com/dinosaurmike/Orbit).
The iPhone version keeps its look, its character and its license.

[MIT](LICENSE). Build it, change it, give it a body; just keep the license notice.
