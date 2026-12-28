"""Pretend servers for Orbit's integration tests, all on this Mac only (127.0.0.1).

* the REAL Orbit Desk (desk/orbit_desk.py) on 47990, with a fixed code and a pretend screen picture
* a stand-in for Hermes on 47991, following docs/NOVA.md
* stand-ins for Claude, ChatGPT (with its sign-in), NVIDIA and Ollama on 47993, which check each request
* a stand-in for Gemini Live on 47992, following Google's published messages

Started by Tools/integration_tests.sh.
"""
import asyncio
import base64
import hashlib
import json
import os
import struct
import sys
import tempfile
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qsl, urlencode

import websockets
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding, rsa

os.environ["HOME"] = tempfile.mkdtemp(prefix="orbit-desk-test-")   # never touch your real pairings
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "desk"))
sys.dont_write_bytecode = True
import orbit_desk as desk  # noqa: E402


def run_desk():
    desk.State.code, desk.State.port, desk.State.name = "123456", 47990, "Test-Mac"
    desk.capture = lambda monitor: b"\xff\xd8pretend picture"   # not your real screen
    server = ThreadingHTTPServer(("127.0.0.1", 47990), desk.Handler)
    server.daemon_threads = True
    server.serve_forever()


class Hermes(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def allowed(self):
        if self.headers.get("Authorization") == "Bearer test-key":
            return True
        self.answer(401, {"error": {"message": "Invalid API key"}})
        return False

    def answer(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/v1/capabilities" and self.allowed():
            self.answer(200, {"object": "hermes.api_server.capabilities", "platform": "hermes-agent"})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if not self.allowed():
            return
        assert self.path == "/v1/chat/completions" and body["model"] == "hermes-agent" and body["stream"]
        assert self.headers["X-Hermes-Session-Key"].startswith("nova:orbit:")
        last = body["messages"][-1]["content"]
        last = last if isinstance(last, str) else last[0]["text"]
        if "Results from the iPhone" in last:
            text = "Es läuft gerade " + ("Clair de Lune." if "Clair de Lune" in last else "nichts.")
        else:
            text = 'Mal sehen. [[express {"expression":"curious"}]][[now_playing {}]]'
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(b'event: hermes.tool.progress\ndata: {"tool":"calendar"}\n\n')
        for i in range(0, len(text), 5):
            piece = {"choices": [{"delta": {"content": text[i:i + 5]}}]}
            self.wfile.write(f"data: {json.dumps(piece)}\n\n".encode())
            self.wfile.flush()
        self.wfile.write(b"data: [DONE]\n\n")
        self.close_connection = True


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


class Minds(BaseHTTPRequestHandler):
    """Each plays the same scene: two tools, then an answer; then one silent tool; then thanks."""
    protocol_version = "HTTP/1.1"
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pending = {}
    log_message = Hermes.log_message
    answer = Hermes.answer

    def stream(self, lines, kind="text/event-stream"):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Connection", "close")
        self.end_headers()
        for line in lines:
            text = json.dumps(line)
            self.wfile.write((f"data: {text}\n\n" if "event" in kind else text + "\n").encode())
            self.wfile.flush()
        self.close_connection = True

    def right_key(self, given):
        if given in ("test-key", "Bearer test-key", "Bearer access-2"):
            return True
        self.answer(401, {"error": {"message": "bad key"}})
        return False

    def do_GET(self):
        path, _, query = self.path.partition("?")
        if path == "/openai/api/accounts/authorize":
            q = dict(parse_qsl(query))
            assert q["client_id"] == "dynamic_agent_client" and q["agent_name_hint"] == "Orbit" and q["code_challenge_method"] == "S256", q
            assert q["ext_agent_host_id"].startswith("urn:uuid:") and q["resource"] == "https://api.openai.com/v1" and q["response_type"] == "code", q
            assert set(q["scope"].split()) == set("openid profile email offline_access resource.invoke chatgpt.tokens.use.direct".split()), q
            assert q["redirect_uri"].startswith("http://127.0.0.1:") and q["redirect_uri"].endswith("/auth/callback"), q
            Minds.pending = q
            self.send_response(302)
            self.send_header("Location", q["redirect_uri"] + "?" + urlencode({"code": "c0de", "state": q["state"], "client_id": "oaiapp_test", "scope": q["scope"]}))
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif path == "/openai/.well-known/jwks.json":
            n = Minds.key.public_key().public_numbers()
            self.answer(200, {"keys": [{"kty": "RSA", "kid": "k", "n": b64(n.n.to_bytes(256, "big")), "e": b64(n.e.to_bytes(3, "big"))}]})
        elif path == "/claude/v1/models" and self.right_key(self.headers["x-api-key"]):
            effort = {"capabilities": {"effort": {"supported": True}}}
            self.answer(200, {"data": [{"id": "tool-model", "display_name": "Tool", **effort}, {"id": "old", "display_name": "Old"}]})
        elif path == "/openai/v1/models" and self.right_key(self.headers["Authorization"]):
            self.answer(200, {"models": [{"slug": "tool-model", "display_name": "Tool", "visibility": "list"}, {"slug": "x", "visibility": "hide"}]})
        elif path == "/nvidia/v1/models":
            self.answer(200, {"data": [{"id": "tool-model"}, {"id": "embed-x"}]})
        elif path == "/api/tags" and self.right_key(self.headers["Authorization"]):
            self.answer(200, {"models": [{"name": "a-blind", "capabilities": ["completion"]}, {"name": "tool-model", "capabilities": ["tools"]}]})

    def do_POST(self):
        raw = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path.startswith("/openai/api/accounts/oauth/"):
            return self.oauth(dict(parse_qsl(raw.decode())))
        body = json.loads(raw)
        if not self.right_key(self.headers["x-api-key"] or self.headers["Authorization"]):
            return
        try:
            {"/claude/v1/messages": self.claude, "/openai/v1/responses": self.chatgpt, "/nvidia/v1/chat/completions": self.nvidia, "/api/chat": self.ollama}[self.path](body)
        except AssertionError as e:
            traceback.print_exc()
            self.answer(418, {"error": {"message": f"wrong request: {e}"[:180]}})

    def oauth(self, form):
        if self.path.endswith("/revoke"):
            assert form["token"] == "refresh-2" and form["client_id"] == "oaiapp_test"
            return self.answer(200, {})
        assert form["client_id"] == "oaiapp_test" and form["resource"] == "https://api.openai.com/v1", form
        tokens = {"token_type": "Bearer", "expires_in": 3600}
        if form["grant_type"] == "refresh_token":
            assert form["refresh_token"] == "refresh-1", form
            return self.answer(200, {**tokens, "access_token": "access-2", "refresh_token": "refresh-2"})
        q = Minds.pending
        assert form["code"] == "c0de" and form["redirect_uri"] == q["redirect_uri"], form
        assert b64(hashlib.sha256(form["code_verifier"].encode()).digest()) == q["code_challenge"], form
        claims = {"iss": "https://auth.openai.com", "aud": "oaiapp_test", "sub": "u1", "email": "me@example.com", "nonce": q["nonce"], "exp": time.time() + 3600}
        text = b64(b'{"alg":"RS256","kid":"k"}') + "." + b64(json.dumps(claims).encode())
        signed = text + "." + b64(Minds.key.sign(text.encode(), padding.PKCS1v15(), hashes.SHA256()))
        self.answer(200, {**tokens, "access_token": "access-1", "refresh_token": "refresh-1", "id_token": signed, "scope": q["scope"]})

    @staticmethod
    def scene(words):
        """What to say and which tools to call, from the last thing said."""
        if "Was läuft?" in words:
            return "", [("express", {"expression": "curious"}), ("look", {"where": "down"})]
        if "Lächle" in words:
            return "Gern.", [("express", {"expression": "happy"})]
        return {"Danke": "Bitte."}.get(words, "OK" if "just: OK" in words else "Es läuft gerade " + words + "."), []

    def claude(self, body):
        assert self.headers["anthropic-version"] == "2026-10-21" and body["model"] == "tool-model" and body["max_tokens"] and body["stream"]
        assert "thinking" not in body and "temperature" not in body and body["output_config"] == {"effort": "low"}
        messages, owed = body["messages"], set()
        for i, m in enumerate(messages):
            assert m["role"] == ("user" if i % 2 == 0 else "assistant"), messages
            given = [b["tool_use_id"] for b in m["content"] if b["type"] == "tool_result"]
            assert set(given) == owed and [b["type"] for b in m["content"]][:len(given)] == ["tool_result"] * len(given), messages
            owed = {b["id"] for b in m["content"] if b["type"] == "tool_use"}
            assert all(b.get("signature") == f"sig{i}" for b in m["content"] if b["type"] == "thinking"), messages
        last = messages[-1]["content"]
        words = last[-1]["text"] if last[-1]["type"] == "text" else last[1]["content"]
        if last[-1]["type"] == "image":
            assert last[-1]["source"]["media_type"] == "image/jpeg" and [t["name"] for t in body["tools"]] == ["express", "look", "web_search"]
        text, calls = self.scene(words)
        events = [{"type": "message_start", "message": {}}, {"type": "content_block_start", "index": 0, "content_block": {"type": "thinking", "thinking": "", "signature": ""}},
                  {"type": "content_block_delta", "index": 0, "delta": {"type": "signature_delta", "signature": f"sig{len(messages)}"}}, {"type": "content_block_stop", "index": 0}]
        n = 1
        if text:
            events += [{"type": "content_block_start", "index": n, "content_block": {"type": "text", "text": ""}}]
            events += [{"type": "content_block_delta", "index": n, "delta": {"type": "text_delta", "text": c}} for c in text]
            events += [{"type": "content_block_stop", "index": n}]
            n += 1
        for name, args in calls:
            half = json.dumps(args)
            events += [{"type": "content_block_start", "index": n, "content_block": {"type": "tool_use", "id": f"t{len(messages)}{name}", "name": name, "input": {}}}]
            events += [{"type": "content_block_delta", "index": n, "delta": {"type": "input_json_delta", "partial_json": p}} for p in (half[:7], half[7:])]
            events += [{"type": "content_block_stop", "index": n}]
            n += 1
        self.stream(events + [{"type": "message_delta", "delta": {"stop_reason": "tool_use" if calls else "end_turn"}}, {"type": "message_stop"}])

    def chatgpt(self, body):
        assert body["store"] is False and body["stream"] is True and body["model"] == "tool-model" and isinstance(body["input"], list)
        assert not set(body) & {"max_output_tokens", "temperature", "previous_response_id", "metadata", "truncation", "user"}, body.keys()
        if "tools" in body:
            assert [t["type"] for t in body["tools"]] == ["namespace", "web_search"] and [t["name"] for t in body["tools"][0]["tools"]] == ["express", "look"]
        asked = [i["call_id"] for i in body["input"] if i["type"] == "function_call"]
        assert asked == [i["call_id"] for i in body["input"] if i["type"] == "function_call_output"], body["input"]
        last = body["input"][-1]["content"]
        words = last[-1]["text"]
        if last[0]["type"] == "input_image":
            words = body["input"][-2]["output"]
        text, calls = self.scene(words)
        events = [{"type": "response.output_text.delta", "delta": c} for c in text]
        if text:
            events += [{"type": "response.output_item.done", "item": {"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": text}]}}]
        for name, args in calls:
            events += [{"type": "response.output_item.done", "item": {"type": "function_call", "namespace": "orbit", "name": name, "call_id": f"c{len(asked)}{name}", "arguments": json.dumps(args)}}]
        self.stream(events + [{"type": "response.completed", "response": {}}])

    def nvidia(self, body):
        assert body["model"] == "tool-model" and body["stream"]
        asked = [c["id"] for m in body["messages"] for c in m.get("tool_calls", [])]
        assert asked == [m["tool_call_id"] for m in body["messages"] if m["role"] == "tool"], body["messages"]
        last = body["messages"][-1]["content"]
        if isinstance(last, list):   # this one can't see: Orbit should ask again without the picture
            assert last[1]["image_url"]["url"].startswith("data:image/jpeg;base64,")
            return self.answer(400, {"error": {"message": "not a multimodal model"}})
        text, calls = self.scene(body["messages"][-2]["content"] if "can't see pictures" in last else last)
        pieces = [{"content": c} for c in text]
        for i, (name, args) in enumerate(calls):
            half = json.dumps(args)
            pieces += [{"tool_calls": [{"index": i, "id": f"c{len(asked)}{name}", "type": "function", "function": {"name": name, "arguments": half[:7]}}]}, {"tool_calls": [{"index": i, "function": {"arguments": half[7:]}}]}]
        self.stream([{"choices": [{"delta": p, "finish_reason": None}]} for p in pieces] + [{"choices": [{"delta": {}, "finish_reason": "stop"}]}, "[DONE]"])

    def ollama(self, body):
        assert body["model"] == "tool-model" and body["think"] is False and body["options"]["num_ctx"] > 8000
        asked = [c["function"]["name"] for m in body["messages"] for c in m.get("tool_calls", [])]
        assert asked == [m["tool_name"] for m in body["messages"] if m["role"] == "tool"], body["messages"]
        last = body["messages"][-1]
        text, calls = self.scene(body["messages"][-2]["content"] if "images" in last else last["content"])
        lines = [{"message": {"role": "assistant", "content": c}, "done": False} for c in text]
        if calls:
            lines += [{"message": {"role": "assistant", "content": "", "tool_calls": [{"function": {"name": n, "arguments": a}} for n, a in calls]}, "done": False}]
        self.stream(lines + [{"message": {"role": "assistant", "content": ""}, "done": True}], "application/x-ndjson")


TONE = b"".join(struct.pack("<h", 3000 if i // 40 % 2 else -3000) for i in range(4800))   # 0.2 s at 24 kHz


async def gemini(ws):
    async def send(**message):
        await ws.send(json.dumps(message))

    if ws.request.headers.get("x-goog-api-key") != "test-key":
        await ws.close(1008, "API key not valid")
        return
    setup = json.loads(await ws.recv())["setup"]
    if setup.get("tools") and any("googleSearch" in t for t in setup["tools"]):
        await ws.close(1007, "tools can't be combined")   # Orbit should try again without
        return
    assert setup["generationConfig"]["responseModalities"] == ["AUDIO"], setup
    resumed = setup.get("sessionResumption", {}).get("handle")
    await send(setupComplete={})
    if resumed:
        assert resumed == "carry-on"
        await send(serverContent={"outputTranscription": {"text": "Back again."}})
        await send(serverContent={"turnComplete": True})
    heard = 0
    async for raw in ws:
        message = json.loads(raw)
        if "realtimeInput" in message:
            heard += len(base64.b64decode(message["realtimeInput"]["audio"]["data"]))
            if heard == 16_000 and not resumed:   # half a second of you
                await send(serverContent={"inputTranscription": {"text": "What's playing?"}})
                await send(toolCall={"functionCalls": [{"id": "c1", "name": "now_playing", "args": {}}]})
        elif "toolResponse" in message:
            answer = message["toolResponse"]["functionResponses"][0]
            assert answer["id"] == "c1", answer
            await send(serverContent={"outputTranscription": {"text": "It's " + answer["response"]["result"]}})
            await send(serverContent={"modelTurn": {"parts": [{"inlineData": {"mimeType": "audio/pcm;rate=24000", "data": base64.b64encode(TONE).decode()}}]}})
            await send(serverContent={"interrupted": True})
            await send(serverContent={"turnComplete": True})
            await send(sessionResumptionUpdate={"resumable": True, "newHandle": "carry-on"})
            await send(goAway={"timeLeft": "1s"})


async def main():
    threading.Thread(target=run_desk, daemon=True).start()
    hermes = ThreadingHTTPServer(("127.0.0.1", 47991), Hermes)
    hermes.daemon_threads = True
    threading.Thread(target=hermes.serve_forever, daemon=True).start()
    minds = ThreadingHTTPServer(("127.0.0.1", 47993), Minds)
    minds.daemon_threads = True
    threading.Thread(target=minds.serve_forever, daemon=True).start()
    async with websockets.serve(gemini, "127.0.0.1", 47992):
        print("ready", flush=True)
        await asyncio.Future()


asyncio.run(main())
