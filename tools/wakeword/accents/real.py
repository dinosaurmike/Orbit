"""Turns real recordings (a FLEURS .tar.gz, or AMI .parquet files) into a long stream of openWakeWord features, one per 80 ms.

usage: real.py IN.tar.gz|IN.parquet[+IN2.parquet ...] OUT.npy MAX_HOURS SEED [noisy]
Recordings are joined into 30 s pieces at varied loudness; "noisy" adds room echo and background to half of them.
"""
import sys
if "--help" in sys.argv or len(sys.argv) < 5: print(__doc__); sys.exit(0)
import glob, io, random, tarfile, time
from pathlib import Path
import numpy as np, pyarrow.parquet as pq, soundfile as sf
from scipy.signal import fftconvolve, resample_poly
from openwakeword.utils import AudioFeatures
H = Path(__file__).resolve().parent
src, out, hours, seed, noisy = sys.argv[1], sys.argv[2], float(sys.argv[3]), int(sys.argv[4]), "noisy" in sys.argv
rng = np.random.default_rng(seed); random.seed(seed)
PIECE, want = 30 * 16000, int(hours * 120)
af = AudioFeatures(inference_framework="onnx", melspec_model_path=str(H / "oww/melspectrogram.onnx"),
                   embedding_model_path=str(H / "oww/embedding_model.onnx"), ncpu=4)
rirs = [sf.read(f, dtype="float32")[0] for f in sorted(glob.glob(str(H / "data/rir/*.wav")))] if noisy else []
noise = np.load(H / "data/noise16k.npy", mmap_mode="r") if noisy else None


def finish(x):
    if noisy and rng.random() < 0.5:
        r = random.choice(rirs); r = r[:, 0] if r.ndim > 1 else r
        x = fftconvolve(x, r / (np.abs(r).max() + 1e-9))[:PIECE]; x = x / (np.abs(x).max() + 1e-9) * 0.8
        i = rng.integers(0, len(noise) - PIECE); b = np.array(noise[i:i + PIECE], dtype=np.float32)
        x = x + b * np.sqrt((np.mean(x ** 2) + 1e-9) / (np.mean(b ** 2) + 1e-9) / 10 ** (rng.uniform(0, 20) / 10))
    return (np.clip(x, -1, 1) * 32767).astype(np.int16)


def recordings():
    """Every recording's file content, one after the other."""
    if src.endswith(".tar.gz"):
        with tarfile.open(src, "r|gz") as tar:
            for f in tar:
                if f.isfile() and f.name.endswith(".wav"): yield tar.extractfile(f).read()
        return
    for f in src.split("+"):
        for b in pq.ParquetFile(f).iter_batches(batch_size=64, columns=["audio"]):
            for a in b.column(0).to_pylist(): yield a["bytes"]


feats, batch, buf, n, t0 = [], [], np.zeros(0, np.float32), 0, time.time()
for f in recordings():
    if n >= want: break
    x, sr = sf.read(io.BytesIO(f), dtype="float32")
    if len(x) < 1600: continue  # a few recordings are empty
    if x.ndim > 1: x = x[:, 0]
    if sr != 16000: x = resample_poly(x, 16000, sr)
    buf = np.concatenate([buf, x / (np.abs(x).max() + 1e-6) * rng.uniform(0.15, 0.9)])
    while len(buf) >= PIECE and n < want:
        batch.append(finish(buf[:PIECE])); buf = buf[PIECE:]; n += 1
        if len(batch) == 16 or n == want:
            feats.append(af.embed_clips(np.stack(batch), batch_size=64).reshape(len(batch), -1, 96).astype(np.float16)); batch = []
            if n % 80 == 0: print(f"{n / 120:.1f} of {hours} h, about {(time.time() - t0) / n * (want - n):.0f} s left", flush=True)
if batch: feats.append(af.embed_clips(np.stack(batch), batch_size=64).reshape(len(batch), -1, 96).astype(np.float16))
feats = np.concatenate(feats); np.save(out, feats)
print(out, feats.shape, f"{len(feats) / 120:.1f} h in {time.time() - t0:.0f} s", flush=True)
