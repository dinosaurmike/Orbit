"""Trains Orbit's name detector on English, German and Mandarin speakers.

usage: train.py OUT_DIR [STEPS] [MAX_NEG_WEIGHT] [HIDDEN]
Shows its progress every 1000 steps and keeps every version; stopped, it goes on from the last one. Pick a version with score.py.
Same method as ../train.py (openWakeWord features, a small network), with three groups of speakers and much more real speech.
"""
import sys
if "--help" in sys.argv or len(sys.argv) < 2: print(__doc__); sys.exit(0)
import json, time
from pathlib import Path
import numpy as np
import torch
from torch import nn
H = Path(__file__).resolve().parent
F = H / "feats"
torch.set_num_threads(6)
GROUPS = ("us", "de", "zh")
L = lambda n: np.load(F / f"{n}.npy").astype(np.float32)
windows = lambda a: np.lib.stride_tricks.sliding_window_view(a, (16, 96), axis=(1, 2))[:, :, 0]  # pieces, steps, 16, 96


class Net(nn.Module):
    def __init__(self, hidden=128):
        super().__init__()
        self.layers = nn.Sequential(
            nn.Flatten(), nn.Dropout(0.1), nn.Linear(16 * 96, hidden), nn.LayerNorm(hidden), nn.ReLU(),
            nn.Dropout(0.3), nn.Linear(hidden, hidden), nn.LayerNorm(hidden), nn.ReLU(), nn.Dropout(0.3),
            nn.Linear(hidden, 1), nn.Sigmoid())

    def forward(self, x): return self.layers(x)


def wakes(s, thr):
    """Counts like the app: two 80 ms steps in a row over the threshold, then 1.5 s of ignoring itself."""
    two = (s[1:] >= thr) & (s[:-1] >= thr)
    n, last = 0, -100
    for i in np.flatnonzero(two):
        if i - last > 19: n += 1; last = i
    return n


val = np.load(H / "data/validation_set_features.npy")
half = len(val) // 2
val_test = np.lib.stride_tricks.sliding_window_view(val[half:], (16, 96))[:, 0]
real_test = {g: windows(np.load(F / f"real_{g}_test.npy")) for g in ("de", "zh")}


def table(run, part, thrs=(0.3, 0.5, 0.7)):
    """run: windows -> scores. Uses the first half of the real test speech; score.py keeps the second for the end."""
    sv = run(val_test)
    sr = {}
    for g, w in real_test.items():
        k = len(w) // 2; p = w[:k] if part == 0 else w[k:]
        sr[g] = run(p.reshape(-1, 16, 96)).reshape(len(p), -1)
    ps = {g: run(L(f"{g}_pos_steps")).reshape(-1, 6) for g in GROUPS}
    ns = {g: run(L(f"{g}_neg_test")) for g in GROUPS}
    rows = []
    for t in thrs:
        row = {"thr": t}
        for g in GROUPS:
            o = ps[g] >= t
            row[f"caught_{g}"] = float((o[:, 1:] & o[:, :-1]).any(1).mean()); row[f"fooled_{g}"] = float((ns[g] >= t).mean())
        row["false_per_h"] = wakes(sv, t) / (len(sv) * 0.08 / 3600)
        for g, s in sr.items(): row[f"false_per_h_{g}"] = sum(wakes(x, t) for x in s) / (s.size * 0.08 / 3600)
        rows.append(row)
    return rows


def show(tag, rows):
    for r in rows:
        print(f"{tag} t{r['thr']}: caught " + " ".join(f"{g} {100 * r['caught_' + g]:.0f}%" for g in GROUPS)
              + " | fooled " + " ".join(f"{g} {100 * r['fooled_' + g]:.1f}%" for g in GROUPS)
              + f" | false wakes per hour: general {r['false_per_h']:.2f}, German {r['false_per_h_de']:.2f}, Mandarin {r['false_per_h_zh']:.2f}", flush=True)


out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
STEPS = int(sys.argv[2]) if len(sys.argv) > 2 else 15000
MAXW = float(sys.argv[3]) if len(sys.argv) > 3 else 10.0
HID = int(sys.argv[4]) if len(sys.argv) > 4 else 256
torch.manual_seed(0); rng = np.random.default_rng(0)
pos = {g: L(f"{g}_pos") for g in GROUPS}
adv = {g: L(f"{g}_neg") for g in GROUPS}
quiet = L("noise")
real_neg = np.lib.stride_tricks.sliding_window_view(val[:half - 16], (16, 96))[:, 0]
real = {g: windows(np.load(F / f"real_{g}_train.npy")) for g in ("de", "zh")}
talk = windows(np.concatenate([np.load(F / f"ami_train{k}.npy") for k in "AB"]))  # recorded meetings
acav = np.memmap(H / "data/acav_part.npy", dtype=np.float16, mode="r", offset=128).reshape(-1, 16, 96)
more = np.memmap(H / "data/acav_more.bin", dtype=np.float16, mode="r").reshape(-1, 16, 96)[:1_000_000]  # the rest is kept for testing
print({k: len(v) for k, v in pos.items()}, {k: len(v) for k, v in adv.items()}, {k: v.shape[:2] for k, v in real.items()}, acav.shape, flush=True)

net = Net(HID)
opt = torch.optim.AdamW(net.parameters(), lr=1e-3, weight_decay=1e-3)
sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=5e-4, total_steps=STEPS, pct_start=0.1)
start, log = 0, []
if (out / "resume.pt").exists():
    c = torch.load(out / "resume.pt", weights_only=False)
    net.load_state_dict(c["net"]); opt.load_state_dict(c["opt"]); sched.load_state_dict(c["sched"]); start, log = c["step"], c["log"]
    rng = np.random.default_rng(start); print("resumed at step", start, flush=True)


def scores(x, bs=8192):
    net.eval(); res = []
    with torch.no_grad():
        for i in range(0, len(x), bs): res.append(net(torch.from_numpy(np.ascontiguousarray(x[i:i + bs], dtype=np.float32)))[:, 0].numpy())
    net.train(); return np.concatenate(res)


def pick(a, n): return a[rng.integers(0, len(a), n)]
def pick2(w, n): return w[rng.integers(0, w.shape[0], n), rng.integers(0, w.shape[1], n)]


bce, t0 = nn.BCELoss(reduction="none"), time.time()
for step in range(start + 1, STEPS + 1):
    P = [pick(pos[g], 128) for g in GROUPS]
    N = [pick(adv["us"], 192), pick(adv["de"], 128), pick(adv["zh"], 128), pick(quiet, 64), pick(real_neg, 512),
         pick2(real["de"], 320), pick2(real["zh"], 320), pick(acav, 1536), pick(more, 1536), pick2(talk, 1280)]
    x = torch.from_numpy(np.concatenate([a.astype(np.float32) for a in P + N]))
    y = torch.zeros(len(x)); y[:128 * len(GROUPS)] = 1
    p = net(x)[:, 0]
    w = 1 + (MAXW - 1) * min(1.0, step / (STEPS * 0.3))  # false wakes count for more and more
    l = bce(p, y); isneg = (y == 0) & (p > 0.02)
    loss = l[y > 0].mean() + w * (l[isneg].sum() / max(1, int(isneg.sum())))
    opt.zero_grad(); loss.backward(); opt.step(); sched.step()
    if step % 1000 == 0 or step == STEPS:
        each = (time.time() - t0) / (step - start)
        print(f"step {step}/{STEPS} loss {loss.item():.4f}, {each * 1000:.0f} ms a step, about {each * (STEPS - step) / 60:.0f} min left", flush=True)
        rows = table(scores, 0); show("  ", rows[:2]); log.append({"step": step, "rows": rows})
        torch.save(net.state_dict(), out / f"step{step}.pt")
        torch.save({"net": net.state_dict(), "opt": opt.state_dict(), "sched": sched.state_dict(), "step": step, "log": log}, out / "resume.pt")
        json.dump(log, open(out / "log.json", "w"))

