"""Precompute the fixed inverse-STFT window envelope in StemSplit's six-stem export.

Usage: python tool/optimize_demucs.py ORIGINAL.onnx OUTPUT.onnx
Requires numpy and onnx for this build-time operation. No learned parameter changes.
The original exporter expands a constant overlap-add into hundreds of ScatterND
updates; retaining all those work buffers can exhaust the phone's available RAM.
"""
from pathlib import Path
import hashlib
import math
import sys
import numpy as np
import onnx
from onnx import numpy_helper

source, target = map(Path, sys.argv[1:])
payload = source.read_bytes()
if hashlib.sha256(payload).hexdigest() != '7ce55792e2231c93fbf92de95f5fd5b3a5e6c89f7db690dfd693e8f1dce56869':
    raise ValueError('Expected the pinned StemSplitio htdemucs_6s_fp16weights export')
model = onnx.load_from_string(payload)
g = model.graph
n_fft, hop, segment = 4096, 1024, 343980
blocks = math.ceil(segment / hop)
length = (blocks + 3) * hop
window = (0.5 - 0.5*np.cos(2*np.pi*np.arange(n_fft)/n_fft))**2
envelope = np.zeros(length + n_fft, dtype=np.float64)
for frame in range(blocks + 4):
    start = frame*hop
    envelope[start:start+n_fft] += window
envelope = envelope[n_fft//2:n_fft//2+length].clip(min=1e-11).astype(np.float32)
division = next(node for node in g.node if node.name == '/real_istft/Div')
assert division.input[1] == '/real_istft/Cast_1_output_0'
division.input[1] = 'xianyin_fixed_window_envelope'
g.initializer.append(numpy_helper.from_array(envelope, division.input[1]))

# Backward liveness removes only computations disconnected from every output.
needed = {v.name for v in g.output}
live = []
for node in reversed(g.node):
    if any(name in needed for name in node.output):
        live.append(node)
        needed.update(node.input)
initializers = [v for v in g.initializer if v.name in needed]
before = len(g.node)
del g.node[:]
g.node.extend(reversed(live))
del g.initializer[:]
g.initializer.extend(initializers)
target.write_bytes(model.SerializeToString())
print(f'{before} -> {len(g.node)} nodes, {target.stat().st_size} bytes')
