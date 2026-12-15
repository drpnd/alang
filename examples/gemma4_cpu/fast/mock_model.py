#!/usr/bin/env python3
"""Write a small model.safetensors with the tensors of Gemma 4 E2B / E4B.

    mock_model.py OUT.safetensors [--seed S] [--heads Q --kv-heads K]
                  [--hidden H --layers N --inter I --vocab V]

The options make other sizes: "--hidden 2560 --heads 8 --kv-heads 2
--inter 10240 --layers 6" has the layers of E4B (to measure speed; the
numbers mean nothing).

The file has the names, types (bf16) and kinds of shapes of the real
checkpoints, at a size that runs in a moment: hidden size 64, 6 layers
(every third one global, with heads of 512; the others local, with heads
of 256), 2 query heads and 1 key/value head, an MLP of 128 (256 in the
two last layers, which take their keys and values from earlier layers,
like the double-wide MLP of E2B), per-layer inputs of 16, and 8192
tokens, so that the prompt of the tests fits.

examples/gemma4_cpu/fast/reference.py computes the forward pass of such a file
with numpy; examples/gemma4_cpu/fast/test_mock.sh compares gemma4_fast with it.
"""
import json
import struct
import sys

import numpy as np

H = 64
NL = 6
CYCLE = 3
NH = 2
NKV = 1
HD_LOCAL = 256
HD_GLOBAL = 512
INTER = 128
NSHARED = 2
PD = 16
VOCAB = 8192


def bf16_bytes(a):
    """float32 array -> bf16 bytes (round to nearest even)."""
    a = np.ascontiguousarray(a, dtype=np.float32)
    u = a.view(np.uint32).astype(np.uint64)
    u = (u + 0x7FFF + ((u >> 16) & 1)) >> 16
    return u.astype(np.uint16).tobytes()


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    out = sys.argv[1]
    global NH, NKV, H, NL, INTER, VOCAB
    seed = 1
    if "--seed" in sys.argv:
        seed = int(sys.argv[sys.argv.index("--seed") + 1])
    if "--heads" in sys.argv:
        NH = int(sys.argv[sys.argv.index("--heads") + 1])
    if "--kv-heads" in sys.argv:
        NKV = int(sys.argv[sys.argv.index("--kv-heads") + 1])
    if "--hidden" in sys.argv:
        H = int(sys.argv[sys.argv.index("--hidden") + 1])
    if "--layers" in sys.argv:
        NL = int(sys.argv[sys.argv.index("--layers") + 1])
    if "--inter" in sys.argv:
        INTER = int(sys.argv[sys.argv.index("--inter") + 1])
    if "--vocab" in sys.argv:
        VOCAB = int(sys.argv[sys.argv.index("--vocab") + 1])
    rng = np.random.default_rng(seed)
    tensors = []

    def add(name, a):
        tensors.append((name, np.asarray(a, dtype=np.float32)))

    def mat(rows, cols, scale=1.0):
        return rng.standard_normal((rows, cols)) * scale / np.sqrt(cols)

    def norm(n):
        return 1.0 + 0.2 * rng.standard_normal(n)

    p = "model.language_model."
    add(p + "embed_tokens.weight", rng.standard_normal((VOCAB, H)) * 0.5)
    add(p + "embed_tokens_per_layer.weight", rng.standard_normal((VOCAB, NL * PD)))
    add(p + "per_layer_model_projection.weight", mat(NL * PD, H))
    add(p + "per_layer_projection_norm.weight", norm(PD))
    add(p + "norm.weight", norm(H))
    for i in range(NL):
        q = p + f"layers.{i}."
        hd = HD_GLOBAL if i % CYCLE == CYCLE - 1 else HD_LOCAL
        inter = INTER * 2 if i >= NL - NSHARED else INTER
        add(q + "input_layernorm.weight", norm(H))
        add(q + "post_attention_layernorm.weight", norm(H))
        add(q + "pre_feedforward_layernorm.weight", norm(H))
        add(q + "post_feedforward_layernorm.weight", norm(H))
        add(q + "post_per_layer_input_norm.weight", norm(H))
        add(q + "self_attn.q_proj.weight", mat(NH * hd, H))
        add(q + "self_attn.k_proj.weight", mat(NKV * hd, H))
        add(q + "self_attn.v_proj.weight", mat(NKV * hd, H))
        add(q + "self_attn.o_proj.weight", mat(H, NH * hd))
        add(q + "self_attn.q_norm.weight", norm(hd))
        add(q + "self_attn.k_norm.weight", norm(hd))
        add(q + "mlp.gate_proj.weight", mat(inter, H))
        add(q + "mlp.up_proj.weight", mat(inter, H))
        add(q + "mlp.down_proj.weight", mat(H, inter))
        add(q + "per_layer_input_gate.weight", mat(PD, H))
        add(q + "per_layer_projection.weight", mat(H, PD))
        add(q + "layer_scalar", [0.5 + 0.5 * rng.random()])

    # the header lists the tensors in the order of their names, as the
    # safetensors library writes it; the bytes follow in the same order
    tensors.sort(key=lambda t: t[0])
    header = {"__metadata__": {"format": "pt"}}
    blobs = []
    pos = 0
    for name, a in tensors:
        b = bf16_bytes(a)
        header[name] = {"dtype": "BF16", "shape": list(a.shape),
                        "data_offsets": [pos, pos + len(b)]}
        blobs.append(b)
        pos += len(b)
    text = json.dumps(header, separators=(",", ":")).encode()
    text += b" " * ((8 - len(text) % 8) % 8)
    with open(out, "wb") as f:
        f.write(struct.pack("<Q", len(text)))
        f.write(text)
        for b in blobs:
            f.write(b)
    return 0


sys.exit(main())
