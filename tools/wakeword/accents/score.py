"""Compares name detectors fairly: each at the setting where it false-alarms as rarely as the old one.

usage: score.py choose|final OLD.onnx MODEL [MODEL ...]
  MODEL = a stepN.pt, or several joined with + (their weights are averaged), or an .onnx file
"choose" looks at 124 hours of everyday sound for picking a model, "final" at another 124 hours never looked at before,
and each at its own set of recorded meetings. Three lines per model: at the app's 0.5; at the setting with as many
false alarms in everyday sound as the old one; and "strict", the lowest setting that is no worse in real speech either.
"""
import sys
if "--help" in sys.argv or len(sys.argv) < 4 or sys.argv[1] not in ("choose", "final"): print(__doc__); sys.exit(0)
from pathlib import Path
import numpy as np, torch
H = Path(__file__).resolve().parent; F = H / "feats"; torch.set_num_threads(4)
part = 0 if sys.argv[1] == "choose" else 1
more = np.memmap(H / "data/acav_more.bin", dtype=np.float16, mode="r").reshape(-1, 16, 96)
at = 1_000_000 + part * 350_000; hours = 350_000 * 1.28 / 3600
val = np.load(H / "data/validation_set_features.npy", mmap_mode="r"); half = len(val) // 2
steps = np.lib.stride_tricks.sliding_window_view(val[half:], (16, 96))[:, 0]
slide = lambda a: np.lib.stride_tricks.sliding_window_view(a, (16, 96), axis=(1, 2))[:, :, 0]
G = ("us", "de", "zh")


def weights(name):
    if name.endswith(".onnx"):
        import onnxruntime as ort
        o = ort.SessionOptions(); o.intra_op_num_threads = 4
        m = ort.InferenceSession(name, o); i = m.get_inputs()[0]
        return ("onnx", m, i.name, i.shape[0])
    sd = [torch.load(f) for f in name.split("+")]
    return {k: sum(d[k] for d in sd) / len(sd) for k in sd[0]}


def runner(w):
    if isinstance(w, tuple):
        _, m, n, b = w
        def run(x):
            x = np.ascontiguousarray(x, dtype=np.float32)
            if isinstance(b, int): p = np.array([m.run(None, {n: x[i:i + b]})[0].reshape(-1)[0] for i in range(len(x))])
            else: p = m.run(None, {n: x})[0].reshape(-1)
            p = np.clip(p.astype(np.float64), 1e-7, 1 - 1e-7); return np.log(p / (1 - p))
    else:
        from torch import nn
        hid = w["layers.2.weight"].shape[0]
        net = nn.Sequential(nn.Flatten(), nn.Dropout(0.1), nn.Linear(1536, hid), nn.LayerNorm(hid), nn.ReLU(), nn.Dropout(0.3),
                            nn.Linear(hid, hid), nn.LayerNorm(hid), nn.ReLU(), nn.Dropout(0.3), nn.Linear(hid, 1))
        net.load_state_dict({k.removeprefix("layers."): v for k, v in w.items()}); net.eval()
        def run(x):
            with torch.no_grad(): return net(torch.from_numpy(np.ascontiguousarray(x, dtype=np.float32)))[:, 0].numpy().astype(np.float64)
    return lambda x: np.concatenate([run(x[i:i + 8192]) for i in range(0, len(x), 8192)])


def wakes(s, t):
    two = (s[1:] >= t) & (s[:-1] >= t); n, last = 0, -100
    for i in np.flatnonzero(two):
        if i - last > 19: n += 1; last = i
    return n


def both(s, t): o = s >= t; return (o[..., 1:] & o[..., :-1]).any(-1)


real = {g: slide(np.load(F / f"real_{g}_test.npy")) for g in ("de", "zh")}
real = {g: (w[:len(w) // 2] if part == 0 else w[len(w) // 2:]) for g, w in real.items()}
real["en"] = slide(np.load(F / ("ami_choose.npy" if part == 0 else "ami_final.npy")))
pos = {g: np.load(F / f"{g}_pos_steps.npy") for g in G}; neg = {g: np.load(F / f"{g}_neg_test.npy") for g in G}
budget = limit = None
for name in sys.argv[2:]:
    run = runner(weights(name))
    a = run(more[at:at + 350_000]); v = run(steps)
    r = {g: run(w.reshape(-1, 16, 96)).reshape(len(w), -1) for g, w in real.items()}
    p = {g: run(x).reshape(-1, 6) for g, x in pos.items()}; n = {g: run(x) for g, x in neg.items()}
    if budget is None: budget = max(1, int((a >= 0).sum())); print(f"old: {budget} of 350000 windows ({hours:.0f} h) wake it", flush=True)
    fair = float(np.sort(a)[-budget - 1]) + 1e-6
    ok = lambda t: int((a >= t).sum()) <= limit[0] and wakes(v, t) + sum(wakes(x, t) for g in r for x in r[g]) <= limit[1]
    if limit is None: limit = (budget, wakes(v, 0.0) + sum(wakes(x, 0.0) for g in r for x in r[g]))
    strict = next(t for t in np.arange(-3, 12, 0.1) if ok(t) and ok(t + 0.1) and ok(t + 0.2))
    for tag, t in (("at 0.5", 0.0), ("fair  ", fair), ("strict", strict)):
        print(f"{name[-60:]:60} {tag} logit {t:5.2f} | windows {int((a >= t).sum()):4d} | stream " +
              f"{wakes(v, t)} de {sum(wakes(x, t) for x in r['de'])} zh {sum(wakes(x, t) for x in r['zh'])} meetings {sum(wakes(x, t) for x in r['en'])} | caught " +
              " ".join(f"{g} {100 * both(p[g], t).mean():.0f}%" for g in G) + " | fooled " +
              " ".join(f"{g} {100 * (n[g] >= t).mean():.1f}%" for g in G), flush=True)
