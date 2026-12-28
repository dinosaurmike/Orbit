# NOVA, coding agents and webhooks

## What is connected

Orbit talks to NOVA through the interface the existing **Nova Glasses** app already uses: the API server of the
**Hermes Agent**. The calls below were taken from that app's source, not invented. They were tested against a
local stand-in (`Tools/test_servers.py`), **not yet against your live server**.

| Call | Used for |
|---|---|
| `GET /v1/capabilities` | "Test the connection" |
| `POST /v1/chat/completions` (`model: hermes-agent`, `stream: true`) | every turn, with the conversation so far |

Headers: `Authorization: Bearer <API_SERVER_KEY>`, `X-Hermes-Session-Key: nova:orbit:<random id>` (NOVA's long-term
memory of you), `X-Hermes-Session-Id`, and for Cloudflare Access `CF-Access-Client-Id` / `CF-Access-Client-Secret`.
A key is only sent over https, or over http inside your home network or Tailscale.

Your voice becomes text on the iPhone (Apple speech recognition, on the device). NOVA's answer is spoken by an
iPhone voice, or by ElevenLabs if you add a key (`/v1/text-to-speech/{voice}/stream`, `/v1/voices`).

**MCP servers and your services** stay where they are: in Hermes. NOVA uses them as always; Orbit shows
what it's working on ("NOVA: calendar…"). Orbit needs no access to them.

## Adapter: how NOVA moves Orbit

Hermes can't call functions on the iPhone. So Orbit's instructions ask NOVA to write a small tag in its answer:

```
Let me see. [[express {"expression":"curious"}]][[now_playing {}]]
```

Orbit takes the tags out before speaking, runs them, and, if a tool has an answer, sends it as the next message
("Results from the iPhone: …"). This is a convention of this app only; nothing in Hermes has to change.

## Set it up

Settings › Conversation › NOVA: address (a profile address `…/p/name` works), API key, *Test the connection*, allow
speech recognition. *Daily briefing* adds a short briefing to the first hello of the day.

NOVA Cloud and VoiceOrion were looked at but not connected: the Hermes interface already covers what Orbit needs.

## Agents through Orbit Desk (recommended)

[Orbit Desk](../../desk/README.md) works unchanged with Claude Code, Codex, Cursor and any MCP client, encrypted.
Start it on your computer, then Settings › Computer › *Find my computer* and type the six digits.

## Straight to the iPhone: webhook

For Hermes, build servers and scripts. Off until you switch it on in Settings › Computer.

```bash
curl -X POST http://<iPhone>:47804/notify -H "Authorization: Bearer <token>" \
  -d '{"kind":"build_done","source":"Xcode","message":"Release is ready","id":"build-42"}'
```

| `kind` | Orbit |
|---|---|
| `needs_input` | first in line; blue edge until it has told you |
| `failed`, `test_failed` | worried look and sound |
| `build_done`, `done` | happy look and twinkle |
| `info` | last |

The same `id`, or the same words again, count once. It can only take short news: there is nothing to read or control.
It is not encrypted, so use it only in a network you trust, and only works while Orbit is on the screen.

`Tools/orbit_notify.py` does this for you (Python only):

```bash
Tools/orbit_notify.py setup http://<iPhone>:47804/notify      # asks for the token, once
Tools/orbit_notify.py run --build --source Xcode -- xcodebuild -scheme App build
Tools/orbit_notify.py run --tests --source Tests -- npm test
Tools/orbit_notify.py hook --source Hermes                    # as an agent's hook, JSON on stdin
```

The iPhone's address can change; a fixed one in your router's settings avoids that.
