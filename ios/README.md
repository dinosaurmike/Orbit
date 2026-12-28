# Orbit for iPhone

A native iOS version of [Orbit](../README.md), the AI desk companion: Swift, SwiftUI and Apple's own
frameworks, no web view and no third-party packages. It is built for an iPhone 16 lying sideways on
a charger, runs on any iPhone or iPad with iOS 18, and speaks German and English. The Android app is untouched.

* [Feature matrix, Android and iOS, and what iOS doesn't allow](docs/FEATURE_MATRIX.md)
* [Architecture](docs/ARCHITECTURE.md)
* [The AIs: Gemini, Claude, ChatGPT, NVIDIA, Ollama, NOVA](docs/PROVIDERS.md)
* [NOVA (Hermes), coding agents and webhooks](docs/NOVA.md)
* [What was tested, and what still needs a real iPhone](docs/TESTING.md)

## Install it on your iPhone

You need a Mac with Xcode 26 or newer (built with 27.1) and an Apple developer account.

1. **iPhone:** connect it by cable, unlock it, tap *Trust*. Switch on Settings › Privacy & Security ›
   **Developer Mode** (it restarts).
2. **Xcode:** Settings › Accounts: sign in with your Apple account.
3. **Your team:** the project is set to team `DF2W66DL4L`. For another one, create `Config/Local.xcconfig`
   with `DEVELOPMENT_TEAM = YOURTEAMID`. If the app ID `com.darkomitru.orbit` belongs to someone else,
   change it in `project.yml` and run `xcodegen`.
4. **Run:** open `Orbit.xcodeproj`, choose your iPhone, press ▶. Xcode registers the app ID and makes the
   profile by itself. Or, from the terminal:

   ```bash
   Tools/install_on_iphone.sh          # lists your iPhones
   Tools/install_on_iphone.sh <UDID>   # builds, signs, installs, opens
   ```

With a paid developer account the app runs for a year before it has to be installed again.

## First start

A six-step set-up asks for the [AI](docs/PROVIDERS.md) (Gemini, Claude, ChatGPT, NVIDIA, Ollama or your NOVA
server), the microphone and camera, and your name. Every step can be skipped.

| | |
|---|---|
| Tap the eyes | talk, or stop |
| Double tap | sleep, or wake |
| Press and hold | settings |
| Swipe across | next or previous song while music plays; otherwise a stroke |

For a permanent place on the desk: Settings › Device › *Always on the desk*, and
**Guided Access** (iOS Settings › Accessibility › Guided Access, then triple-click the side button in Orbit).

## Develop

`Orbit.xcodeproj` is made from `project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen); run
`xcodegen` after adding files.

```bash
xcodebuild test -project Orbit.xcodeproj -scheme Orbit -destination 'platform=iOS Simulator,name=iPhone 17'
Tools/integration_tests.sh "iPhone 17"     # real Orbit Desk, stand-ins for the AIs (needs uv)
```

Keys never belong in the project: they are typed into the app and kept in the Keychain.

Licence: MIT, like Orbit itself, with its copyright notice. Credits for the wake word networks and
services are in [LICENSES.txt](Orbit/Resources/LICENSES.txt) and in the app under *Device*.
