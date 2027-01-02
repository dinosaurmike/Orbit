"""Converts the Mandarin phrases to Piper sound numbers, for say.py. Usage: zhids.py OUT.json

Needs a newer Piper than the rest (1.3.0 can't read Chinese), so run it with its own venv: pip install "piper-tts[zh]==1.9.3"
"""
import json, sys
from pathlib import Path
if "--help" in sys.argv or len(sys.argv) != 2: print(__doc__); sys.exit(0)
from piper_tts import PiperVoice
H = Path(__file__).resolve().parent; T = H / "texts"
texts = ["嘿，欧比特。"] + [t.strip() for f in ("neg_zh.txt", "test_zh.txt") for t in open(T / f) if t.strip()]
out = {}
for name in ("zh_CN-chaowen-medium", "zh_CN-huayan-medium", "zh_CN-xiao_ya-medium"):  # the last two only for testing
    v = PiperVoice.load(str(H / "voices" / f"{name}.onnx"))
    out[name] = {t: [v.phonemes_to_ids(p) for p in v.phonemize(t) if p] for t in dict.fromkeys(texts)}
    print(name, len(out[name]), "phrases, e.g.", texts[0], out[name][texts[0]], flush=True)
json.dump(out, open(sys.argv[1], "w"))
