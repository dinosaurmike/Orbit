"""Turns a trained version into the app's orbit.onnx, with its sensitivity built in.

usage: finish.py STEP.pt[+STEP2.pt ...] SETTING OUT.onnx
SETTING is the setting found by score.py (a logit); in the finished file it sits exactly at the app's 0.5.
"""
import sys
if "--help" in sys.argv or len(sys.argv) != 4: print(__doc__); sys.exit(0)
import numpy as np, onnx, onnxruntime as ort, torch
from torch import nn
files, shift, out = sys.argv[1].split("+"), float(sys.argv[2]), sys.argv[3]
sd = [torch.load(f) for f in files]; w = {k: sum(d[k] for d in sd) / len(sd) for k in sd[0]}
h = w["layers.2.weight"].shape[0]
class Net(nn.Module):
    def __init__(self):
        super().__init__()
        self.layers = nn.Sequential(nn.Flatten(), nn.Dropout(0.1), nn.Linear(16 * 96, h), nn.LayerNorm(h), nn.ReLU(), nn.Dropout(0.3),
                                    nn.Linear(h, h), nn.LayerNorm(h), nn.ReLU(), nn.Dropout(0.3), nn.Linear(h, 1), nn.Sigmoid())
    def forward(self, x): return self.layers(x)
net = Net(); net.load_state_dict(w); net.eval()
x = torch.randn(1, 16, 96); before = torch.logit(net(x)).item()
with torch.no_grad(): net.layers[10].bias -= shift
torch.onnx.export(net, x, out, input_names=["input"], output_names=["score"], opset_version=17, dynamo=False)
p = ort.InferenceSession(out).run(None, {"input": x.numpy()})[0]
print(out, "hidden", h, "shape", p.shape, f"logit {before:.3f} -> {np.log(p / (1 - p)).item():.3f}")
