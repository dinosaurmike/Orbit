"""Plays the same spoken clips to several name detectors, step by step as OrbitEar.kt does, and compares them.

usage: compare.py CLIPS_PER_GROUP NAME=MODEL.onnx [NAME=MODEL.onnx ...]
Caught / woke = two 80 ms steps in a row at or over 0.5. All speakers are ones the training never used.
"""
import sys
if "--help" in sys.argv or len(sys.argv) < 3: print(__doc__); sys.exit(0)
import random, time
from collections import Counter, deque
from pathlib import Path
import numpy as np, onnxruntime as ort
from scipy.signal import fftconvolve, resample, resample_poly
import soundfile as sf
H = Path(__file__).resolve().parent
N = int(sys.argv[1]); names = [a.split("=")[0] for a in sys.argv[2:]]; paths = [a.split("=")[1] for a in sys.argv[2:]]
sys.argv = ["say.py", "-", "0", "777", "0", "test_de.txt:piper:none:-"]
import say  # the same speech makers, with our own seed and speakers
o = ort.SessionOptions(); o.intra_op_num_threads = 2
load = lambda f: ort.InferenceSession(str(f), o, providers=["CPUExecutionProvider"])
mel_m, emb_m, ears = load(H / "oww/melspectrogram.onnx"), load(H / "oww/embedding_model.onnx"), [load(p) for p in paths]
run = lambda s, x: s.run(None, {s.get_inputs()[0].name: x.astype(np.float32)})[0]
noise = np.load(H / "data/noise16k.npy", mmap_mode="r")
rirs = [sf.read(f, dtype="float32")[0] for f in sorted((H / "data/rir").glob("*.wav"))]


def stream(pcm):
    mel, emb, out = deque(maxlen=76), deque(maxlen=16), []
    buf = np.concatenate([np.zeros(480), pcm])
    for at in range(0, len(buf) - 1760 + 1, 1280):
        for row in run(mel_m, buf[None, at:at + 1760]).reshape(-1, 32) / 10 + 2: mel.append(row)
        if len(mel) < 76: continue
        emb.append(run(emb_m, np.stack(mel)[None, :, :, None]).reshape(96))
        if len(emb) == 16:
            w = np.stack(emb)[None]; out.append([float(run(e, w).reshape(-1)[0]) for e in ears])
    return np.array(out)


T = lambda f: [t.strip() for t in open(say.find(f)) if t.strip()]
ker, lib, own = ["de_DE-kerstin-medium"], ["libritts_r"], ["zh_CN-huayan-medium", "zh_CN-xiao_ya-medium"]
HEY_DE, HEY_ZH = ["Hey Orbit."], ["嘿，欧比特。"]
G = [  # group, texts, engine, voices, speakers, pitch, True = the name
    ("American: 'Hey Orbit'", ["Hey Orbit."], "piper", lib, (800, 904), 1.0, True),
    ("American: all names", ["Orbit.", "Hey Orbit.", "Orby.", "Hey Orby."], "piper", lib, (800, 904), 1.0, True),
    ("American, child's pitch: 'Hey Orbit'", ["Hey Orbit."], "piper", lib, (800, 904), 1.35, True),
    ("German voice: 'Hey Orbit'", HEY_DE, "piper", ker, None, 1.0, True),
    ("German voice: just 'Orbit'", ["Orbit."], "piper", ker, None, 1.0, True),
    ("German voice, child's pitch: 'Hey Orbit'", HEY_DE, "piper", ker, None, 1.35, True),
    ("Chinese speakers: 'Hey Orbit' in English", ["hˈA ˈɔɹbət."], "kokoro", ["ipa"], (0, 10), 1.0, True),
    ("Chinese speakers: name the Chinese way", HEY_ZH, "kokoro", ["zh"], (90, 100), 1.0, True),
    ("Chinese, child's pitch: the Chinese way", HEY_ZH, "kokoro", ["zh"], (0, 10), 1.35, True),
    ("Chinese, other voice maker: Chinese way", HEY_ZH, "piper", own, None, 1.0, True),
    ("no name: American phrases, sound-alikes", T("neg.txt"), "piper", lib, (800, 904), 1.0, False),
    ("no name: German sentences", T("test_de.txt"), "piper", ker, None, 1.0, False),
    ("no name: German sound-alikes", T("neg_de.txt"), "piper", ker, None, 1.0, False),
    ("no name: Mandarin sentences", T("test_zh.txt"), "kokoro", ["zh"], (0, 10), 1.0, False),
    ("no name: Mandarin sound-alikes", T("neg_zh.txt"), "kokoro", ["zh"], (90, 100), 1.0, False),
    ("no name: Mandarin, other voice maker", T("test_zh.txt") + T("neg_zh.txt"), "piper", own, None, 1.0, False),
]
t0, k, rows = time.time(), 0, []
woke = [Counter() for _ in ears]
for gi, (label, texts, engine, voices, span, pitch, is_name) in enumerate(G):
    rng = np.random.default_rng(500 + gi); random.seed(gi); hits = []
    for i in range(N):
        say.child = 0
        job = ([texts[i % len(texts)]], engine, [voices[i % len(voices)]], span)
        r = None
        for extra in range(5):
            say.seed = 7000 + gi * 50 + extra; r = say.make((i, job))
            if r is not None: break
        if r is None: continue
        a = r[1].astype(np.float32) / 32768
        if pitch > 1: a = resample(a, int(len(a) / pitch))
        if rng.random() < 0.5:  # half of them across a room
            x = random.choice(rirs); x = x[:, 0] if x.ndim > 1 else x
            a = fftconvolve(a, x / np.abs(x).max())[:len(a) + 4000]; a = a / np.abs(a).max() * 0.9
        a = a * rng.uniform(0.15, 0.8)
        pcm = np.concatenate([np.zeros(32000), a, np.zeros(12800)]); j = rng.integers(0, len(noise) - len(pcm))
        b = np.array(noise[j:j + len(pcm)]); pcm = pcm + b * np.sqrt(np.mean(a ** 2) / (np.mean(b ** 2) + 1e-9) / 10 ** (rng.uniform(5, 25) / 10))
        s = stream(np.round(np.clip(pcm, -1, 1) * 32767))
        h = ((s[1:] >= 0.5) & (s[:-1] >= 0.5)).any(0); hits.append(h)
        for e, x in enumerate(h):
            if x and not is_name: woke[e][texts[i % len(texts)]] += 1
        k += 1
        if k % 100 == 0: print(f"{k}/{N * len(G)} clips, about {(time.time() - t0) / k * (N * len(G) - k):.0f} s left", flush=True)
    rows.append((label, np.mean(hits, 0)))
    print(f"RESULT {label:44} " + "  ".join(f"{n} {100 * v:3.0f}%" for n, v in zip(names, rows[-1][1])), flush=True)
for n, w in zip(names, woke): print("woke wrongly,", n, dict(w.most_common(12)), flush=True)
