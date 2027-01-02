"""Runs ../feat.py (same echo, noise and placement) in portions, with progress shown.

usage: feats.py CLIPS.npz|silence:COUNT OUT.npy COPIES end|any|steps SEED
"""
import sys
if "--help" in sys.argv or len(sys.argv) != 6: print(__doc__); sys.exit(0)
import random, time
from pathlib import Path
import numpy as np
H = Path(__file__).resolve().parent
src, out, copies, place, seed = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], int(sys.argv[5])
if src.startswith("silence:"):
    clips = [np.zeros(100, np.int16)] * int(src.split(":")[1])
else:
    clips = list(np.load(src, allow_pickle=True)["clips"])
code = (H.parent / "feat.py").read_text()   # its augment(), rooms, noise and feature maker, unchanged
code = code.replace('clips = np.load(src, allow_pickle=True)["clips"]', "")
start, stop = code.index("# usage"), code.index('if placement == "steps":')
code = code[start:stop].replace("src, out, copies, placement = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]", "placement = place")
code = code.replace("seed = int(sys.argv[5]) if len(sys.argv) > 5 else 0", "")
exec(compile(code, "feat.py", "exec"))
jobs = clips * copies if place != "steps" else clips
t0, feats, done = time.time(), [], 0
for at in range(0, len(jobs), 1000):
    part = jobs[at:at + 1000]; audio = []
    for c in part:
        if place == "steps":
            a, b = rng.bit_generator.state, random.getstate()
            for k in range(6):
                rng.bit_generator.state = a; random.setstate(b); audio.append(augment(c, shift=k * 1280))
        else: audio.append(augment(c))
    feats.append(af.embed_clips(np.stack(audio), batch_size=256).astype(np.float16)); done += len(part)
    print(f"{done}/{len(jobs)}, about {(time.time() - t0) / done * (len(jobs) - done):.0f} s left", flush=True)
feats = np.concatenate(feats); np.save(out, feats); print(out, feats.shape, flush=True)
