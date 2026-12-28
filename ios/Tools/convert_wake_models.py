"""Turns Orbit's three wake-word networks (ONNX, shared with the Android app) into Core ML.

The iOS app then needs no third-party inference library. Every network is checked against ONNX
Runtime afterwards; the script fails if any output differs noticeably.

    uv venv --python 3.12 v && uv pip install --python v/bin/python coremltools onnx onnxruntime numpy
    v/bin/python ios/Tools/convert_wake_models.py
"""
import pathlib
import shutil

import coremltools as ct
import numpy as np
import onnx
import onnxruntime as ort
from coremltools.converters.mil import Builder as mb
from onnx import numpy_helper

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCE = ROOT / "app/src/main/assets/wake"
TARGET = ROOT / "ios/Orbit/Resources/Wake"

# (file, input shape, name in the app). 1760 = 80 ms of new sound + 30 ms of context.
MODELS = [
    ("melspectrogram", (1, 1760), "WakeMel"),
    ("embedding_model", (1, 76, 32, 1), "WakeEmbedding"),
    ("orbit", (1, 16, 96), "WakeOrbit"),
]


def convert(graph, shape):
    consts = {i.name: numpy_helper.to_array(i) for i in graph.initializer}

    @mb.program(input_specs=[mb.TensorSpec(shape=shape)], opset_version=ct.target.iOS17)
    def program(x):
        values = {graph.input[0].name: x}

        def get(name):
            if name in values:
                return values[name]
            c = consts[name]
            return c.astype(np.float32) if c.dtype == np.float64 else c

        for n in graph.node:
            a = {k.name: onnx.helper.get_attribute_value(k) for k in n.attribute}
            i = [get(name) if name else None for name in n.input] if n.op_type != "Constant" else []
            op = n.op_type
            if op == "Constant":
                consts[n.output[0]] = numpy_helper.to_array(a["value"])
                continue
            if op == "Conv":
                pads = a.get("pads", [0] * (2 * len(a["kernel_shape"])))
                half = len(pads) // 2
                pad = [p for k in range(half) for p in (pads[k], pads[k + half])]
                extra = {"bias": i[2]} if len(i) > 2 else {}
                out = mb.conv(x=i[0], weight=i[1], strides=a["strides"], pad_type="custom", pad=pad,
                              dilations=a["dilations"], groups=a["group"], **extra)
            elif op == "MaxPool":
                out = mb.max_pool(x=i[0], kernel_sizes=a["kernel_shape"], strides=a["strides"], pad_type="valid")
            elif op == "LeakyRelu":
                out = mb.leaky_relu(x=i[0], alpha=float(a["alpha"]))
            elif op == "Relu":
                out = mb.relu(x=i[0])
            elif op == "Sigmoid":
                out = mb.sigmoid(x=i[0])
            elif op == "Max":
                out = mb.maximum(x=i[0], y=np.float32(i[1]))
            elif op == "Unsqueeze":
                out = mb.expand_dims(x=i[0], axes=[int(v) for v in i[1]])
            elif op == "Transpose":
                out = mb.transpose(x=i[0], perm=a["perm"])
            elif op == "Pow":
                out = mb.pow(x=i[0], y=np.float32(i[1]))
            elif op in ("Add", "Sub", "Mul", "Div"):
                f = {"Add": mb.add, "Sub": mb.sub, "Mul": mb.mul, "Div": mb.real_div}[op]
                y = i[1] if not isinstance(i[1], np.ndarray) else np.float32(i[1])
                out = f(x=i[0], y=y)
            elif op == "MatMul":
                out = mb.matmul(x=i[0], y=i[1])
            elif op == "Log":
                out = mb.log(x=i[0], epsilon=0.0)
            elif op == "Cast":
                out = mb.identity(x=i[0])
            elif op == "ReduceMax":
                out = mb.reduce_max(x=i[0], axes=list(range(len(i[0].shape))), keep_dims=False)
            elif op == "Clip":
                out = i[0]
                if len(i) > 1 and i[1] is not None:
                    low = i[1] if not isinstance(i[1], np.ndarray) else np.float32(i[1])
                    out = mb.maximum(x=out, y=low)
                if len(i) > 2 and i[2] is not None:
                    out = mb.minimum(x=out, y=np.float32(i[2]))
            elif op == "Reshape":
                out = mb.reshape(x=i[0], shape=[int(v) for v in i[1]])
            elif op == "Flatten":
                out = mb.reshape(x=i[0], shape=[1, -1])
            elif op == "Gemm":
                assert a.get("transB") == 1 and a["alpha"] == 1 and a["beta"] == 1
                out = mb.linear(x=i[0], weight=i[1], bias=i[2])
            elif op == "LayerNormalization":
                out = mb.layer_norm(x=i[0], axes=[-1], gamma=i[1], beta=i[2], epsilon=float(a["epsilon"]))
            else:
                raise SystemExit(f"unsupported layer {op}")
            values[n.output[0]] = out
        # A fixed name for the app, whatever the last layer was called
        return mb.identity(x=values[graph.output[0].name], name="result")

    return ct.convert(program, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS17,
                      compute_precision=ct.precision.FLOAT32, compute_units=ct.ComputeUnit.CPU_ONLY)


rng = np.random.default_rng(4)
TARGET.mkdir(parents=True, exist_ok=True)
for file, shape, name in MODELS:
    model = convert(onnx.load(SOURCE / f"{file}.onnx").graph, shape)
    model.short_description = "Part of Orbit's wake-word ear (openWakeWord-style)"
    path = TARGET / f"{name}.mlpackage"
    shutil.rmtree(path, ignore_errors=True)
    model.save(str(path))
    session = ort.InferenceSession(str(SOURCE / f"{file}.onnx"))
    worst = 0.0
    for scale in ((30, 3000, 20000) if file == "melspectrogram" else (1, 5, 20)):
        x = (rng.standard_normal(shape) * scale).astype(np.float32)
        want = session.run(None, {session.get_inputs()[0].name: x})[0]
        key = model.get_spec().description.input[0].name
        got = list(model.predict({key: x}).values())[0]
        assert got.size == want.size, (got.shape, want.shape)
        worst = max(worst, float(np.abs(got.reshape(-1) - want.reshape(-1)).max()))
    print(f"{name}: input '{key}' {shape} -> {want.shape}, largest difference {worst:.2e}")
    assert worst < 0.02, "the converted network doesn't match"
