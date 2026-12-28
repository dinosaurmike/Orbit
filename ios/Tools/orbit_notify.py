#!/usr/bin/env python3
"""Sends news straight to Orbit on the iPhone, without Orbit Desk. Needs only Python 3.9 or newer.

Once (address and token are in Orbit: Settings > Computer > Webhook; the token is asked for, so it
doesn't end up in your shell's history):

    orbit_notify.py setup http://192.168.1.20:47804/notify

Then:

    orbit_notify.py send done "Backup finished" --source Backup
    orbit_notify.py run --source Build -- xcodebuild -scheme App build
    orbit_notify.py run --tests --source Tests -- npm test
    orbit_notify.py hook --source Hermes          (an agent's hook: reads its JSON from stdin)

`run` passes on the command's output and exit code unchanged. ORBIT_URL and ORBIT_TOKEN replace the
saved settings, for CI.
"""
import argparse
import getpass
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

CONFIG = Path.home() / ".orbit_notify.json"
KINDS = ("done", "build_done", "failed", "test_failed", "needs_input", "info")


def settings():
    try:
        saved = json.loads(CONFIG.read_text())
    except (OSError, ValueError):
        saved = {}
    return os.environ.get("ORBIT_URL") or saved.get("url", ""), os.environ.get("ORBIT_TOKEN") or saved.get("token", "")


def send(kind, message="", source="", event_id=""):
    """Returns "" or what went wrong. Never raises: news must not break the job that sends it."""
    url, token = settings()
    if not url or not token:
        return "not set up yet: orbit_notify.py setup <address>"
    body = json.dumps({"kind": kind, "message": message, "source": source, "id": event_id or uuid.uuid4().hex}).encode()
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))   # it's on your own network
    problem = ""
    for attempt in range(2):   # the same id, so arriving twice counts once
        try:
            request = urllib.request.Request(url, data=body, method="POST", headers={
                "Authorization": f"Bearer {token}", "Content-Type": "application/json"})
            with opener.open(request, timeout=5):
                return ""
        except urllib.error.HTTPError as error:
            try:
                return json.loads(error.read()).get("error", f"error {error.code}")
            except ValueError:
                return f"error {error.code}"
        except (OSError, ValueError) as error:
            problem = f"couldn't reach Orbit ({error}). Is it open on the iPhone, on the same Wi-Fi?"
            if attempt == 0:
                time.sleep(1)
    return problem


def hook(payload):
    """An agent's hook JSON -> (kind, message), or None to stay quiet. The same shapes Orbit Desk knows."""
    if not isinstance(payload, dict):
        return "done", ""
    event = str(payload.get("hook_event_name") or payload.get("type") or payload.get("event") or "").lower()
    message = str(payload.get("message") or payload.get("last-assistant-message") or payload.get("summary") or "")
    if event == "notification":
        return "needs_input", message or "It needs you."
    if not event or any(word in event for word in ("stop", "finish", "complete", "done")):
        if payload.get("stop_hook_active"):
            return None
        failed = str(payload.get("status") or "").lower() in ("error", "failed", "failure")
        return ("failed" if failed else "done"), message
    if "error" in event or "fail" in event:
        return "failed", message
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    p = commands.add_parser("setup")
    p.add_argument("url")
    p = commands.add_parser("send")
    p.add_argument("kind", choices=KINDS)
    p.add_argument("message", nargs="?", default="")
    p.add_argument("--source", default="")
    p.add_argument("--id", default="", help="the same id is only told once")
    p = commands.add_parser("run")
    p.add_argument("--source", default="")
    p.add_argument("--tests", action="store_true", help="a failure is a failing test, not an error")
    p.add_argument("--build", action="store_true", help="success is a finished build")
    p.add_argument("job", nargs=argparse.REMAINDER)
    p = commands.add_parser("hook")
    p.add_argument("--source", default="")
    p.add_argument("json", nargs="?")
    a = parser.parse_args()

    if a.command == "setup":
        token = getpass.getpass("Token: ").strip()
        handle = os.open(CONFIG, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)   # only you can read it
        os.fchmod(handle, 0o600)
        with os.fdopen(handle, "w") as file:
            json.dump({"url": a.url, "token": token}, file)
        problem = send("info", "Hello from your computer!", "Setup")
        print(problem or "Orbit heard it.")
        return 1 if problem else 0
    if a.command == "send":
        problem = send(a.kind, a.message, a.source, a.id)
        if problem:
            print("Orbit:", problem, file=sys.stderr)
        return 1 if problem else 0
    if a.command == "run":
        job = a.job[1:] if a.job[:1] == ["--"] else a.job
        if not job:
            parser.error("what should be run?")
        start = time.time()
        try:
            code = subprocess.call(job)
        except KeyboardInterrupt:
            return 130   # you stopped it yourself: no news
        except OSError as error:
            print(error, file=sys.stderr)
            code = 127
        minutes = round((time.time() - start) / 60)
        took = f"after {minutes} minutes" if minutes > 1 else ""
        kind = ("build_done" if a.build else "done") if code == 0 else ("test_failed" if a.tests else "failed")
        problem = send(kind, took, a.source or Path(job[0]).name)
        if problem:
            print("Orbit:", problem, file=sys.stderr)
        return code if code >= 0 else 128 - code
    # A hook must never disturb the agent: always 0, nothing on stdout
    raw = a.json if a.json is not None else ("" if sys.stdin.isatty() else sys.stdin.read(100_000))
    try:
        news = hook(json.loads(raw) if raw.strip() else {})
    except ValueError:
        news = ("done", "")
    if news:
        problem = send(news[0], news[1], a.source)
        if problem:
            print("Orbit:", problem, file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
