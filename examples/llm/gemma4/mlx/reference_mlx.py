#!/usr/bin/env python3
"""Gemma 4 E2B and E4B in a page of Python and MLX: the reference.

The forward pass of mlx_bridge.cpp written plainly, to be read line by
line against transformers' modeling_gemma4.py: no cache of keys and
values (each call runs the whole sequence) and every product in f32.  It
is slow, but the tests compare the bridge with it.

    python3 examples/llm/gemma4/mlx/reference_mlx.py [MODEL] [--prompt TEXT] [--tokens N]

prints the greedy continuation of <bos>TEXT.  MODEL is a model folder or
a Hugging Face id in the local cache (default google/gemma-4-E4B-it).
Needs mlx, numpy, tokenizers and, for an id, huggingface_hub.
"""
import argparse
import json
import math
import os
import struct
import sys

import mlx.core as mx
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tokenizer_helper import Tokenizer  # noqa: E402

PREFIX = "model.language_model."


def model_dir(model):
    if os.path.isfile(model):
        return os.path.dirname(os.path.abspath(model))
    if os.path.isdir(model):
        return model
    from huggingface_hub import snapshot_download
    return snapshot_download(model, local_files_only=True)


def inv_freq(hd, theta, partial=1.0):
    """Rotary frequencies of a head of hd: pair (i, i + hd/2) turns by
    theta^(-2i/hd) per position for the first partial * hd/2 pairs; the
    rest do not turn ("proportional" RoPE of the full layers)."""
    turned = int(partial * hd // 2)
    f = [theta ** (-2 * i / hd) if i < turned else 0.0 for i in range(hd // 2)]
    return mx.array(f, dtype=mx.float32)


def rms(x, w=None, eps=1e-6):
    x = x * mx.rsqrt(mx.mean(x * x, axis=-1, keepdims=True) + eps)
    return x if w is None else x * w


def gelu(x):  # gelu_pytorch_tanh
    return 0.5 * x * (1 + mx.tanh(math.sqrt(2 / math.pi) * (x + 0.044715 * x * x * x)))


def rope(x, angles):
    """x [T, heads, hd] turned by angles [T, hd/2]."""
    half = x.shape[-1] // 2
    c, s = mx.cos(angles)[:, None, :], mx.sin(angles)[:, None, :]
    x1, x2 = x[..., :half], x[..., half:]
    return mx.concatenate([x1 * c - x2 * s, x2 * c + x1 * s], axis=-1)


class PerLayerTable:
    """embed_tokens_per_layer [vocab, layers * pd] (bf16; 5.6 GB for E4B),
    read from the file a row at a time."""

    def __init__(self, path, name):
        with open(path, "rb") as f:
            n = struct.unpack("<Q", f.read(8))[0]
            t = json.loads(f.read(n))[name]
        assert t["dtype"] == "BF16"
        self.rows = np.memmap(path, dtype=np.uint16, mode="r",
                              offset=8 + n + t["data_offsets"][0], shape=tuple(t["shape"]))

    def __call__(self, ids):
        bits = self.rows[np.array(ids)].astype(np.uint32) << 16
        return mx.array(bits.view(np.float32))


class Gemma4:
    def __init__(self, model):
        d = model_dir(model)
        with open(os.path.join(d, "config.json")) as f:
            config = json.load(f)
        c = config.get("text_config", config)
        path = os.path.join(d, "model.safetensors")
        # lazily: an array is read when it is first used
        self.w = {k[len(PREFIX):]: v for k, v in mx.load(path).items() if k.startswith(PREFIX)}
        self.tok = Tokenizer(os.path.join(d, "tokenizer.json"))

        self.nl, self.h = c["num_hidden_layers"], c["hidden_size"]
        self.nh, self.nkv = c["num_attention_heads"], c["num_key_value_heads"]
        self.pd = c.get("hidden_size_per_layer_input") or 0
        self.window = c["sliding_window"]
        self.eps = c["rms_norm_eps"]
        self.softcap = c.get("final_logit_softcapping") or 0.0
        self.full = [t == "full_attention" for t in c["layer_types"]]
        hd_local = c["head_dim"]
        hd_global = c.get("global_head_dim") or hd_local
        self.hd = [hd_global if f else hd_local for f in self.full]
        # the last num_kv_shared_layers use the keys and values of the
        # last earlier layer of their kind
        first = self.nl - (c.get("num_kv_shared_layers") or 0)
        self.kv_from = [i if i < first else
                        max(j for j in range(first) if self.full[j] == self.full[i])
                        for i in range(self.nl)]
        rp = c["rope_parameters"]
        self.freq = {
            False: inv_freq(hd_local, rp["sliding_attention"]["rope_theta"]),
            True: inv_freq(hd_global, rp["full_attention"]["rope_theta"],
                           rp["full_attention"].get("partial_rotary_factor", 1.0)),
        }
        # transformers scales the embedding by sqrt(h) in bf16
        self.embed_scale = mx.array(math.sqrt(self.h), dtype=mx.bfloat16).astype(mx.float32)
        self.ple = PerLayerTable(path, PREFIX + "embed_tokens_per_layer.weight") if self.pd else None

    def W(self, name):
        return self.w[name].astype(mx.float32)

    def linear(self, x, name):
        return x @ self.W(name).T

    def logits(self, ids):
        """The logits [T, vocab] after each of the tokens ids."""
        T = len(ids)
        x = self.w["embed_tokens.weight"][mx.array(ids)].astype(mx.float32) * self.embed_scale

        if self.pd:
            ctx = self.linear(x, "per_layer_model_projection.weight") / math.sqrt(self.h)
            ctx = rms(ctx.reshape(T, self.nl, self.pd), self.W("per_layer_projection_norm.weight"),
                      self.eps)
            ple = (ctx + self.ple(ids).reshape(T, self.nl, self.pd) * math.sqrt(self.pd)) \
                / math.sqrt(2)

        q_pos = mx.arange(T)[:, None]
        k_pos = mx.arange(T)[None, :]
        causal = k_pos <= q_pos
        sliding = causal & (q_pos - k_pos < self.window)
        mask = {True: mx.where(causal, 0.0, -mx.inf), False: mx.where(sliding, 0.0, -mx.inf)}
        angles = {f: q_pos.astype(mx.float32) * self.freq[f][None, :] for f in (False, True)}

        kv = {}
        for i in range(self.nl):
            p = f"layers.{i}."
            full, hd = self.full[i], self.hd[i]

            xn = rms(x, self.W(p + "input_layernorm.weight"), self.eps)
            q = self.linear(xn, p + "self_attn.q_proj.weight").reshape(T, self.nh, hd)
            q = rope(rms(q, self.W(p + "self_attn.q_norm.weight"), self.eps), angles[full])
            if self.kv_from[i] == i:
                k = self.linear(xn, p + "self_attn.k_proj.weight").reshape(T, self.nkv, hd)
                v = self.linear(xn, p + "self_attn.v_proj.weight").reshape(T, self.nkv, hd)
                k = rope(rms(k, self.W(p + "self_attn.k_norm.weight"), self.eps), angles[full])
                kv[i] = (k, rms(v, None, self.eps))
            k, v = kv[self.kv_from[i]]
            # each key and value head serves nh / nkv query heads; scale 1
            k = mx.repeat(k, self.nh // self.nkv, axis=1)
            v = mx.repeat(v, self.nh // self.nkv, axis=1)
            scores = mx.einsum("qhd,khd->hqk", q, k) + mask[full]
            att = mx.einsum("hqk,khd->qhd", mx.softmax(scores, axis=-1), v)
            att = self.linear(att.reshape(T, self.nh * hd), p + "self_attn.o_proj.weight")
            x = x + rms(att, self.W(p + "post_attention_layernorm.weight"), self.eps)

            xn = rms(x, self.W(p + "pre_feedforward_layernorm.weight"), self.eps)
            g = gelu(self.linear(xn, p + "mlp.gate_proj.weight")) * self.linear(xn, p + "mlp.up_proj.weight")
            x = x + rms(self.linear(g, p + "mlp.down_proj.weight"),
                        self.W(p + "post_feedforward_layernorm.weight"), self.eps)

            if self.pd:
                g = gelu(self.linear(x, p + "per_layer_input_gate.weight")) * ple[:, i, :]
                x = x + rms(self.linear(g, p + "per_layer_projection.weight"),
                            self.W(p + "post_per_layer_input_norm.weight"), self.eps)
            x = x * self.W(p + "layer_scalar")
            mx.eval(x, *kv.get(i, ()))

        x = rms(x, self.W("norm.weight"), self.eps)
        lg = x @ self.w["embed_tokens.weight"].astype(mx.float32).T  # tied
        if self.softcap:
            lg = mx.tanh(lg / self.softcap) * self.softcap
        return lg

    def argmax_all(self, ids):
        """The greedy token after each of ids."""
        return mx.argmax(self.logits(ids), axis=-1).tolist()

    def greedy(self, ids, n):
        out = []
        for _ in range(n):
            out.append(mx.argmax(self.logits(ids + out)[-1]).item())
        return out


def main():
    ap = argparse.ArgumentParser(description="Gemma 4 E2B/E4B in Python and MLX (the reference).")
    ap.add_argument("model", nargs="?", default="google/gemma-4-E4B-it")
    ap.add_argument("--prompt", default="The capital of France is")
    ap.add_argument("--tokens", type=int, default=8)
    args = ap.parse_args()
    m = Gemma4(args.model)
    ids = m.tok.encode("<bos>" + args.prompt)
    print(args.prompt + m.tok.decode(m.greedy(ids, args.tokens)))


if __name__ == "__main__":
    main()
