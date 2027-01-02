"""Makes speech clips (16 kHz) of the phrases in a text file, many voices, several processes.

usage: say.py OUT.npz COUNT SEED CHILD_SHARE GROUP [GROUP ...]
  GROUP = texts.txt:engine:voices:first-last
    engine piper   voices = Piper model names separated by +, first-last = speaker numbers (or - for all)
    engine kokoro  voices = zh (Chinese text) or ipa (phonemes), first-last = place in the sorted voice list
  CHILD_SHARE = share of clips raised to a child-like pitch (0 to 1)
COUNT is for all groups together, shared out equally.
"""
import sys
if "--help" in sys.argv or len(sys.argv) < 6:
    print(__doc__); sys.exit(0)
import json, random, time
from multiprocessing import Pool
from pathlib import Path
import numpy as np
from scipy.signal import resample, resample_poly

HERE = Path(__file__).resolve().parent
out, count, seed, child = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), float(sys.argv[4])
find = lambda f: HERE / "texts" / f if (HERE / "texts" / f).exists() else HERE.parent / f  # English ones: one folder up
groups = []
for g in sys.argv[5:]:
    texts, engine, voices, span = g.split(":")
    groups.append(([t.strip() for t in open(find(texts)) if t.strip()], engine, voices.split("+"),
                   None if span == "-" else tuple(int(x) for x in span.split("-"))))
loaded = {}


def session(path):
    import onnxruntime as ort
    o = ort.SessionOptions(); o.intra_op_num_threads = 1
    return ort.InferenceSession(str(path), o, providers=["CPUExecutionProvider"])


def piper(name):
    if name not in loaded:
        from piper import PiperVoice
        v = PiperVoice.load(str(HERE / "voices" / f"{name}.onnx"))
        v.session = session(HERE / "voices" / f"{name}.onnx")
        loaded[name] = v
    return loaded[name]


def chinese(name, text, length, noise, noise_w):
    """The installed Piper can't read Chinese; zh_ids.json holds the phrases as sound numbers (made by zhids.py)."""
    if "zh_ids" not in loaded:
        loaded["zh_ids"] = json.load(open(HERE / "texts/zh_ids.json"))
    if name not in loaded:
        loaded[name] = (session(HERE / "voices" / f"{name}.onnx"), json.load(open(HERE / "voices" / f"{name}.onnx.json"))["audio"]["sample_rate"])
    net, rate = loaded[name]
    parts = [net.run(None, {"input": np.array([ids], dtype=np.int64), "input_lengths": np.array([len(ids)], dtype=np.int64),
                            "scales": np.array([noise, length, noise_w], dtype=np.float32)})[0].reshape(-1)
             for ids in loaded["zh_ids"][name][text]]
    return np.concatenate(parts), rate


def kokoro():
    if "kokoro" not in loaded:
        from misaki import zh
        vocab = json.load(open(HERE / "voices/kokoro/tokenizer.json"))["model"]["vocab"]
        files = sorted(f for f in (HERE / "voices/kokoro").glob("z*_*.bin"))
        loaded["kokoro"] = (session(HERE / "voices/kokoro/model.onnx"), zh.ZHG2P(version="1.1"), vocab, files)
    return loaded["kokoro"]


def make(job):
    i, (texts, engine, voices, span) = job
    r = random.Random(seed * 1_000_003 + i)
    text = r.choice(texts)
    pitch = r.uniform(1.15, 1.5) if r.random() < child else 1.0
    pace = r.choice([0.8, 0.9, 1.0, 1.0, 1.1, 1.25, 1.4])
    if engine == "piper" and voices[0].startswith("zh_CN"):
        a, rate = chinese(r.choice(voices), text, pace * pitch, r.uniform(0.4, 0.9), r.uniform(0.5, 1.0))
    elif engine == "piper":
        from piper import SynthesisConfig
        v = piper(r.choice(voices)); n = v.config.num_speakers
        who = r.randrange(*(span or (0, n))) if n > 1 else None
        cfg = SynthesisConfig(speaker_id=who, length_scale=pace * pitch,
                              noise_scale=r.uniform(0.4, 0.9), noise_w_scale=r.uniform(0.5, 1.0))
        a = np.concatenate([c.audio_float_array for c in v.synthesize(text, cfg)]); rate = v.config.sample_rate
    else:
        net, g2p, vocab, files = kokoro()
        ps = text if voices[0] == "ipa" else g2p(text)[0]
        ids = [vocab[p] for p in ps if p in vocab]
        who = r.randrange(*(span or (0, len(files))))
        style = np.fromfile(files[who], dtype=np.float32).reshape(-1, 1, 256)[len(ids)]
        names = [x.name for x in net.get_inputs()]
        a = net.run(None, dict(zip(names, (np.array([[0, *ids, 0]], dtype=np.int64), style,
                                           np.array([1 / (pace * pitch)], dtype=np.float32)))))[0].reshape(-1)
        rate = 24000
    a = np.trim_zeros(np.where(np.abs(a) < 2e-3, 0, a))
    if len(a) < 2000:
        return None
    if pitch > 1:
        a = resample(a, int(len(a) / pitch))  # played faster: higher voice and smaller mouth
    a = resample_poly(a, 16000 // 50, rate // 50)
    return text, (a / (np.abs(a).max() + 1e-6) * 0.9 * 32767).astype(np.int16)


if __name__ == "__main__":
    jobs = [(i, groups[i % len(groups)]) for i in range(int(count * 1.03))]
    t0, res, lost = time.time(), [], 0
    with Pool(6) as pool:
        for k, x in enumerate(pool.imap_unordered(make, jobs, chunksize=8), 1):
            if x is None: lost += 1
            else: res.append(x)
            if k % 250 == 0 or k == len(jobs):
                each = (time.time() - t0) / k
                print(f"{k}/{len(jobs)} clips, {each:.3f} s each, about {each * (len(jobs) - k):.0f} s left", flush=True)
    res = res[:count]
    np.savez(out, clips=np.array([c for _, c in res], dtype=object), texts=np.array([t for t, _ in res]))
    print(out, len(res), "clips,", lost, "unusable", flush=True)
