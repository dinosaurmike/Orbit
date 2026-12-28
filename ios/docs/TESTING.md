# Tested, and still to test

State: 27 December 2026, version 0.1.4, Xcode 27.1, iPhone 17 Simulator.

## Done by machine

* **Unit tests:** every expression stays in range, neck limits, easing and following, the firmware's command format,
  hand gestures, the news queue, Orbit Desk's encryption, webhook, NOVA stream and tags, http/https rules, memory,
  reminders, weather, heat, beat detection, voice training.
* **Integration tests over real sockets** (`Tools/integration_tests.sh`): pairing with the real Orbit Desk, news and a
  screenshot; a Gemini Live and a NOVA conversation with stand-in servers, including tools and a wrong key; the
  same conversation, with tools, a photo and a wrong key, through pretend Claude, ChatGPT (with its whole sign-in),
  NVIDIA and Ollama servers that check each request; the wake word networks with computer voices saying "Orbit", "Orby" and something else; a script reaching the webhook.
* **Release build for iPhone (arm64):** signed, installed and started on an iPhone 16; it keeps running, no crash logs.

## Done by hand in the Simulator

Set-up, all six steps · settings: status, talk, character, eyes, privacy, day, computer, neck (not every switch) · pairing
with Orbit Desk · news with blue edge, and a repeat dropped · wrong webhook token refused · NOVA connection test and the
start of a conversation · sleep. `orbit_notify.py` against a stand-in.

## Not tested yet: needs a real iPhone

The Simulator has no camera and no Bluetooth. On the iPhone 16 the app has only been started so far.

- [x] Install and first start
- [ ] Set-up on the iPhone; every permission question, in German
- [ ] Gemini with a real key: talk, interrupt mid-sentence, long conversation, lose the Wi-Fi and get it back
- [ ] NOVA with your real server, including Cloudflare Access or Tailscale; an ElevenLabs voice
- [ ] Claude, NVIDIA and Ollama with a real key or server; how long an answer takes
- [ ] ChatGPT: the real sign-in (OpenAI accepts the request and shows its sign-in page; nobody has signed in yet)
- [ ] Orbit doesn't hear itself on the loudspeaker (echo)
- [ ] "Orbit" and "Orby" from 2 to 3 m, with music, and false alarms over an evening; voice training
- [ ] Eyes follow you smoothly and the right way round, in both landscape directions
- [ ] Faces: meet two people, each is told apart, a stranger is nobody (limits in `People.swift` come from Android)
- [ ] Gestures; covering the camera makes it quiet
- [ ] "What am I holding?", "what's on my screen?"
- [ ] Neck: found by itself, right way round, limits, reconnect after unplugging, firmware update
- [ ] Music library, radio, volume while talking
- [ ] Calendar, weather, reminders, focus
- [ ] Finding Orbit Desk by itself; webhook from another computer
- [ ] An evening on the charger: heat, battery, brightness, dozing, Guided Access
