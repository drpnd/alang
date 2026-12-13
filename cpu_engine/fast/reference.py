#!/usr/bin/env python3
"""The forward pass of cpu_engine/fast/gemma4_fast.al in numpy.

    reference.py MODEL.safetensors [--tokens N] [--prompt T,T,...]
                 [--shared S] [--trace]

The steps are those of cpu_engine/alang_forward.al, in float32 with
numpy's own order of summation, so the numbers agree with gemma4_fast to
about 6 digits, not bit for bit.  The output has the form of
gemma4_fast's: with --trace one line per forward pass ("pos P in T out O
top M", M the largest logit times 10^6), then the N tokens that follow
the prompt.  Meant for the small files of mock_model.py: the whole file
is read into memory.
"""
import json
import struct
import sys

import numpy as np


def load(path):
    with open(path, "rb") as f:
        n = struct.unpack("<Q", f.read(8))[0]
        header = json.loads(f.read(n))
        data = f.read()
    out = {}
    for name, info in header.items():
        if name == "__metadata__":
            continue
        s, e = info["data_offsets"]
        assert info["dtype"] == "BF16", name
        u = np.frombuffer(data[s:e], dtype=np.uint16).astype(np.uint32) << 16
        out[name] = u.view(np.float32).reshape(info["shape"] or [1])
    return out


def rmsnorm(x, w=None, eps=np.float32(1e-6)):
    x = x.astype(np.float32)
    ss = np.float64(np.sum(x.astype(np.float64) ** 2))
    s = np.float32(1.0 / np.sqrt(ss / x.size + 1e-6))
    y = (x * s).astype(np.float32)
    if w is not None:
        y = (y * w).astype(np.float32)
    return y


def gelu(x):
    x = x.astype(np.float64)
    return (0.5 * x * (1 + np.tanh(np.sqrt(2 / np.pi) * (x + 0.044715 * x ** 3)))).astype(np.float32)


def main():
    args = sys.argv[1:]
    path = args[0]
    ntok = 3
    prompt = [2, 818, 5279, 529, 7001, 563]
    nshared = None
    trace = "--trace" in args
    if "--tokens" in args:
        ntok = int(args[args.index("--tokens") + 1])
    if "--prompt" in args:
        prompt = [int(t) for t in args[args.index("--prompt") + 1].replace(",", " ").split()]
    if "--shared" in args:
        nshared = int(args[args.index("--shared") + 1])
    t = load(path)
    p = "model.language_model."
    embed = t[p + "embed_tokens.weight"]
    vocab, h = embed.shape
    nl = 0
    while p + f"layers.{nl}.input_layernorm.weight" in t:
        nl += 1
    pd = t[p + "per_layer_projection_norm.weight"].shape[0]
    if nshared is None:
        nshared = 18 if h == 2560 else 20
    L = []
    hds = []
    for i in range(nl):
        hds.append(t[p + f"layers.{i}.self_attn.q_norm.weight"].shape[0])
    hd_min, hd_max = min(hds), max(hds)
    nh = t[p + "layers.0.self_attn.q_proj.weight"].shape[0] // hds[0]
    nkv = t[p + "layers.0.self_attn.k_proj.weight"].shape[0] // hds[0]
    first_shared = nl - nshared
    for i in range(nl):
        q = p + f"layers.{i}."
        lay = {k: t[q + k] for k in (
            "input_layernorm.weight", "post_attention_layernorm.weight",
            "pre_feedforward_layernorm.weight", "post_feedforward_layernorm.weight",
            "post_per_layer_input_norm.weight", "self_attn.q_proj.weight",
            "self_attn.k_proj.weight", "self_attn.v_proj.weight", "self_attn.o_proj.weight",
            "self_attn.q_norm.weight", "self_attn.k_norm.weight", "mlp.gate_proj.weight",
            "mlp.up_proj.weight", "mlp.down_proj.weight", "per_layer_input_gate.weight",
            "per_layer_projection.weight", "layer_scalar")}
        lay["hd"] = hds[i]
        lay["full"] = hds[i] == hd_max and hd_max != hd_min
        if i < first_shared:
            lay["src"] = i
        else:
            src = first_shared - 1
            while L[src]["full"] != lay["full"]:
                src -= 1
            lay["src"] = src
        L.append(lay)
    cache_k = [[] for _ in range(nl)]
    cache_v = [[] for _ in range(nl)]
    ple_embed = t[p + "embed_tokens_per_layer.weight"]
    ple_proj = t[p + "per_layer_model_projection.weight"]
    ple_norm = t[p + "per_layer_projection_norm.weight"]
    final_norm = t[p + "norm.weight"]

    def rope(x, full, pos):
        hd = x.size
        if full:
            theta, half, fh = 1e6, (hd // 4) // 2, hd // 2
        else:
            theta, half, fh = 1e4, hd // 2, hd // 2
        i = np.arange(half, dtype=np.float64)
        ang = pos * theta ** (-i / fh)
        c = np.cos(ang).astype(np.float32)
        s = np.sin(ang).astype(np.float32)
        x = x.copy()
        x1 = x[:half].copy()
        x2 = x[fh:fh + half].copy()
        x[:half] = x1 * c - x2 * s
        x[fh:fh + half] = x1 * s + x2 * c
        return x

    def forward(tok, pos):
        x = (embed[tok] * np.float32(np.sqrt(h))).astype(np.float32)
        ple_tok = ple_embed[tok] * np.float32(16.0)
        ctx = (ple_proj @ x).astype(np.float32) * np.float32(1 / np.sqrt(h))
        ctx = np.concatenate([rmsnorm(ctx[l * pd:(l + 1) * pd], ple_norm) for l in range(nl)])
        ple_in = ((ctx + ple_tok) * np.float32(1 / np.sqrt(2))).astype(np.float32)
        for li, lay in enumerate(L):
            hd = lay["hd"]
            full = lay["full"]
            xn = rmsnorm(x, lay["input_layernorm.weight"])
            q = (lay["self_attn.q_proj.weight"] @ xn).astype(np.float32).reshape(nh, hd)
            q = np.stack([rope(rmsnorm(q[j], lay["self_attn.q_norm.weight"]), full, pos) for j in range(nh)])
            if lay["src"] == li:
                k = (lay["self_attn.k_proj.weight"] @ xn).astype(np.float32).reshape(nkv, hd)
                v = (lay["self_attn.v_proj.weight"] @ xn).astype(np.float32).reshape(nkv, hd)
                k = np.stack([rope(rmsnorm(k[j], lay["self_attn.k_norm.weight"]), full, pos) for j in range(nkv)])
                v = np.stack([rmsnorm(v[j]) for j in range(nkv)])
                cache_k[li].append(k)
                cache_v[li].append(v)
            K = np.stack(cache_k[lay["src"]][:pos + 1])  # pos, nkv, hd
            V = np.stack(cache_v[lay["src"]][:pos + 1])
            start = 0
            if not full and pos >= 512:
                start = pos - 511
            att = []
            for j in range(nh):
                kvh = j // (nh // nkv)
                sc = (K[start:, kvh, :] @ q[j]).astype(np.float32)
                e = np.exp((sc - sc.max()).astype(np.float64))
                w = (e / e.sum()).astype(np.float32)
                att.append((w @ V[start:, kvh, :]).astype(np.float32))
            att = np.concatenate(att)
            o = (lay["self_attn.o_proj.weight"] @ att).astype(np.float32)
            x = x + rmsnorm(o, lay["post_attention_layernorm.weight"])
            xn = rmsnorm(x, lay["pre_feedforward_layernorm.weight"])
            g = gelu((lay["mlp.gate_proj.weight"] @ xn).astype(np.float32))
            u = (lay["mlp.up_proj.weight"] @ xn).astype(np.float32)
            d = (lay["mlp.down_proj.weight"] @ (g * u)).astype(np.float32)
            x = x + rmsnorm(d, lay["post_feedforward_layernorm.weight"])
            pg = gelu((lay["per_layer_input_gate.weight"] @ x).astype(np.float32))
            pg = pg * ple_in[li * pd:(li + 1) * pd]
            pp = (lay["per_layer_projection.weight"] @ pg).astype(np.float32)
            x = x + rmsnorm(pp, lay["post_per_layer_input_norm.weight"])
            x = (x * lay["layer_scalar"][0]).astype(np.float32)
        xn = rmsnorm(x, final_norm)
        logits = (embed @ xn).astype(np.float64)
        logits = (np.tanh(logits / 30.0) * 30.0).astype(np.float32)
        return int(np.argmax(logits)), float(logits.max())

    out = []
    nxt = 0
    for pos in range(len(prompt) + ntok - 1):
        tok = prompt[pos] if pos < len(prompt) else nxt
        nxt, top = forward(tok, pos)
        if trace:
            print(f"pos {pos} in {tok} out {nxt} top {int(top * 1e6)}")
        if pos >= len(prompt) - 1:
            out.append(nxt)
    print(" ".join(str(v) for v in out))


main()
