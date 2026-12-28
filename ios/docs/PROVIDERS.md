# The AIs Orbit can talk through

Chosen in the app under *Settings › Talk*. Keys and the ChatGPT sign-in are kept in the iPhone's Keychain.

| AI | What you need | Interface | Web search | Default model |
|---|---|---|---|---|
| Gemini Live | [Gemini key](https://aistudio.google.com/apikey) | Live API: hears and speaks by itself | yes | as in `GeminiLive.swift` |
| Claude | [Console key](https://platform.claude.com/settings/keys) | [Messages API](https://platform.claude.com/docs/en/api/messages), streamed | yes | `claude-opus-5-6` |
| ChatGPT | your ChatGPT account | [Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source) for open-source apps (preview), Responses API | yes | the first one your account offers |
| NVIDIA | [free key](https://build.nvidia.com/settings/api-keys) | OpenAI-style chat | no | `nvidia/nemotron-3.5-super-vl-120b-a12b` |
| Ollama | your computer's address, or a key for ollama.com | [Ollama's own chat API](https://docs.ollama.com/api/chat) | no | the first one that can use tools |
| NOVA | your Hermes server | see [NOVA.md](NOVA.md) | its own tools | set by the server |

All but Gemini read and write only: the iPhone turns speech into text by itself, and **ElevenLabs** speaks the
answers. Without an ElevenLabs key, or when it fails, the iPhone's own voice does.

**Claude and plan credit.** Max, Ultra and Team plans include monthly API credit. It has to be
[claimed once](https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers) on claude.ai under
Settings › Billing, which links a Console organization; the key must come from that organization.
Claude Opus 5.6 needs 30-day data retention. If a model declines a question, Anthropic may pass it to another
model by itself (`fallbacks: "default"`; not on Haiku).

**ChatGPT.** You sign in on OpenAI's page. The answer comes back to `http://127.0.0.1:<port>/auth/callback`, a listener
that exists only during the sign-in and is reachable only from the iPhone. The ID token's signature, issuer, audience,
nonce and expiry are checked. Signing out ends the session at OpenAI as well.

**Ollama on a Mac** first answers only that Mac. `launchctl setenv OLLAMA_HOST "0.0.0.0:11434"`, then restart Ollama;
from then on everyone in the same network can use it. Plain http is only accepted at home or over Tailscale.

## Adding another

Implement `TextAI` and `TextTalk` (`Talk/TextAI.swift`), add a case to `ProviderKind`, `Companion.textAI` and
`AIChoice`. Listening, speaking, interrupting, tools and one-off questions come with `TextBrain`.
