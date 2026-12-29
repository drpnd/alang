#!/usr/bin/env python3
"""GGUF files of the tiny models of hf_model.py, as llama.cpp's
convert_hf_to_gguf.py and llama-quantize write them: the reference of the
engine's GGUF reader (lib/llm/gguf.al) and of its kernels of blocks.

hf_model.py PRESET OUT --gguf TYPE calls gguf_file() here with the state
of the model of transformers; it writes OUT/model.gguf and loads into the
model the weights the file stands for (every block made floats again, the
norms and the rows of q and k back as transformers has them), so that
what transformers computes with it is what the engine must compute with
the file.

TYPE, the types of the matrices (the vectors stay f32):

    f32, f16, bf16, q8_0, q4_0, q4_k, q6_k
                      every matrix (and the embeddings) of that type
    q4_k_m            q4_k, and q6_k for the output layer, v and down, as
                      llama.cpp's Q4_K_M has them
    qat               q4_0, and q6_k for the embeddings, as Google's
                      Gemma 4 QAT files have them

A matrix whose rows are no whole blocks of the type becomes q8_0, or f16
when they are no whole blocks of 32 either, as llama-quantize does.

The quantizers are this file's own (any encoding of a block is one the
engine must read); the formats of the blocks are those of ggml-common.h,
and dequantize() here follows gguf-py's quants.py.
"""
import struct

import numpy as np

QK = {"q4_0": 32, "q8_0": 32, "q4_k": 256, "q6_k": 256}
BLOCK_BYTES = {"q4_0": 18, "q8_0": 34, "q4_k": 144, "q6_k": 210}
GGML = {"f32": 0, "f16": 1, "q4_0": 2, "q8_0": 8, "q4_k": 12, "q6_k": 14, "bf16": 30}


def f16(x):
    return np.asarray(x, dtype=np.float32).astype(np.float16)


# ----------------------------------------------------------------- blocks


def quantize(a, t):
    """The rows of the float32 matrix a (rows of whole blocks) as the
    bytes of type t."""
    rows, cols = a.shape
    b = a.reshape(-1, QK[t]).astype(np.float32)
    if t == "q8_0":
        amax = np.abs(b).max(axis=1, keepdims=True)
        d = f16(amax / 127.0).astype(np.float32)
        q = np.where(d == 0, 0, np.round(b / np.where(d == 0, 1, d))).clip(-127, 127).astype(np.int8)
        out = np.concatenate([f16(d).view(np.uint8), q.view(np.uint8)], axis=1)
    elif t == "q4_0":
        imax = np.abs(b).argmax(axis=1)[:, None]
        mx = np.take_along_axis(b, imax, axis=1)
        d = f16(mx / -8.0).astype(np.float32)
        inv = np.where(d == 0, 0, 1.0 / np.where(d == 0, 1, d))
        q = np.trunc(b * inv + 8.5).clip(0, 15).astype(np.uint8)
        q = q[:, :16] | (q[:, 16:] << 4)
        out = np.concatenate([f16(d).view(np.uint8), q], axis=1)
    elif t == "q4_k":
        out = np.stack([q4k_block(x) for x in b])
    elif t == "q6_k":
        out = np.stack([q6k_block(x) for x in b])
    else:
        raise ValueError(t)
    out = out.reshape(rows, -1)
    assert out.shape[1] == cols // QK[t] * BLOCK_BYTES[t]
    return out


def q4k_block(x):
    """256 values as a Q4_K block: 8 parts of 32, each a scale and a min
    of 6 bits times d and dmin."""
    parts = x.reshape(8, 32)
    lo = np.minimum(parts.min(axis=1), 0.0)
    hi = parts.max(axis=1)
    scale = (hi - lo) / 15.0
    mins = -lo
    d = f16(scale.max() / 63.0).astype(np.float32)
    dmin = f16(mins.max() / 63.0).astype(np.float32)
    sc = np.zeros(8, dtype=np.int64) if d == 0 else np.round(scale / d).clip(0, 63).astype(np.int64)
    m = np.zeros(8, dtype=np.int64) if dmin == 0 else np.round(mins / dmin).clip(0, 63).astype(np.int64)
    q = np.zeros((8, 32), dtype=np.uint8)
    for j in range(8):
        step = np.float32(d * np.float32(sc[j]))
        if step > 0:
            q[j] = np.round((parts[j] + np.float32(dmin * np.float32(m[j]))) / step).clip(0, 15)
    s = np.zeros(12, dtype=np.uint8)
    for j in range(4):
        s[j] = (sc[j] & 63) | ((sc[j + 4] >> 4) << 6)
        s[j + 4] = (m[j] & 63) | ((m[j + 4] >> 4) << 6)
        s[j + 8] = (sc[j + 4] & 15) | ((m[j + 4] & 15) << 4)
    qs = np.zeros(128, dtype=np.uint8)
    for c in range(4):
        qs[32 * c:32 * c + 32] = q[2 * c] | (q[2 * c + 1] << 4)
    return np.concatenate([f16([d]).view(np.uint8), f16([dmin]).view(np.uint8), s, qs])


def q6k_block(x):
    """256 values as a Q6_K block: 16 parts of 16, each a signed scale of
    8 bits times d, values of 6 bits less 32."""
    parts = x.reshape(16, 16)
    amax = np.abs(parts).max(axis=1)
    scale = amax / 31.0
    d = f16(scale.max() / 127.0).astype(np.float32)
    sc = np.zeros(16, dtype=np.int64) if d == 0 else np.round(scale / d).clip(0, 127).astype(np.int64)
    q = np.full((16, 16), 32, dtype=np.int64)
    for j in range(16):
        step = np.float32(d * np.float32(sc[j]))
        if step > 0:
            q[j] = np.round(parts[j] / step).clip(-32, 31) + 32
    v = q.reshape(256)
    ql = np.zeros(128, dtype=np.uint8)
    qh = np.zeros(64, dtype=np.uint8)
    for h in range(2):
        for l in range(32):
            q1, q2, q3, q4 = (int(v[h * 128 + l + 32 * k]) for k in range(4))
            ql[h * 64 + l] = (q1 & 15) | ((q3 & 15) << 4)
            ql[h * 64 + l + 32] = (q2 & 15) | ((q4 & 15) << 4)
            qh[h * 32 + l] = (q1 >> 4) | ((q2 >> 4) << 2) | ((q3 >> 4) << 4) | ((q4 >> 4) << 6)
    return np.concatenate([ql, qh, sc.astype(np.int8).view(np.uint8), f16([d]).view(np.uint8)])


def q4k_scale_min(s):
    sc = np.zeros(8, dtype=np.int64)
    m = np.zeros(8, dtype=np.int64)
    for j in range(8):
        if j < 4:
            sc[j], m[j] = s[j] & 63, s[j + 4] & 63
        else:
            sc[j] = (s[j + 4] & 15) | ((s[j - 4] >> 6) << 4)
            m[j] = (s[j + 4] >> 4) | ((s[j] >> 6) << 4)
    return sc, m


def dequantize(raw, t, n):
    """The n values of the bytes raw of type t as float32 (the steps of
    gguf-py's quants.py, each an f32 operation)."""
    if t == "f32":
        return np.frombuffer(raw, dtype=np.float32)[:n].copy()
    if t == "f16":
        return np.frombuffer(raw, dtype=np.float16)[:n].astype(np.float32)
    if t == "bf16":
        return (np.frombuffer(raw, dtype=np.uint16)[:n].astype(np.uint32) << 16).view(np.float32)
    b = np.frombuffer(raw, dtype=np.uint8).reshape(-1, BLOCK_BYTES[t])
    if t == "q8_0":
        d = b[:, :2].copy().view(np.float16).astype(np.float32)
        return (d * b[:, 2:].copy().view(np.int8).astype(np.float32)).reshape(-1)[:n]
    if t == "q4_0":
        d = b[:, :2].copy().view(np.float16).astype(np.float32)
        q = b[:, 2:]
        v = np.concatenate([q & 15, q >> 4], axis=1).astype(np.int8) - np.int8(8)
        return (d * v.astype(np.float32)).reshape(-1)[:n]
    if t == "q4_k":
        out = np.zeros((b.shape[0], 256), dtype=np.float32)
        for i, blk in enumerate(b):
            d = blk[0:2].copy().view(np.float16).astype(np.float32)[0]
            dmin = blk[2:4].copy().view(np.float16).astype(np.float32)[0]
            sc, m = q4k_scale_min(blk[4:16])
            qs = blk[16:144]
            for j in range(8):
                q = ((qs[32 * (j // 2):32 * (j // 2) + 32] >> (4 * (j % 2))) & 15).astype(np.float32)
                ds = np.float32(d * np.float32(sc[j]))
                dm = np.float32(dmin * np.float32(m[j]))
                out[i, 32 * j:32 * j + 32] = ds * q - dm
        return out.reshape(-1)[:n]
    if t == "q6_k":
        out = np.zeros((b.shape[0], 256), dtype=np.float32)
        for i, blk in enumerate(b):
            ql, qh = blk[0:128], blk[128:192]
            sc = blk[192:208].copy().view(np.int8).astype(np.float32)
            d = blk[208:210].copy().view(np.float16).astype(np.float32)[0]
            for h in range(2):
                for l in range(32):
                    hb = int(qh[h * 32 + l])
                    a, c = int(ql[h * 64 + l]), int(ql[h * 64 + l + 32])
                    qv = [(a & 15) | ((hb & 3) << 4), (c & 15) | (((hb >> 2) & 3) << 4),
                          (a >> 4) | (((hb >> 4) & 3) << 4), (c >> 4) | (((hb >> 6) & 3) << 4)]
                    for k in range(4):
                        j = h * 128 + l + 32 * k
                        out[i, j] = np.float32(d * sc[j // 16]) * np.float32(qv[k] - 32)
        return out.reshape(-1)[:n]
    raise ValueError(t)


# ------------------------------------------------------------- the file


class Writer:
    """The settings and tensors of a GGUF file (version 3)."""

    def __init__(self, arch):
        self.kv = []
        self.tensors = []
        self.arch = arch
        self.str("general.architecture", arch)
        self.u32("general.quantization_version", 2)

    def _key(self, k):
        return k if k.startswith(("general.", "tokenizer.")) else self.arch + "." + k

    def u32(self, k, v):
        self.kv.append((self._key(k), 4, struct.pack("<I", v)))

    def f32(self, k, v):
        self.kv.append((self._key(k), 6, struct.pack("<f", v)))

    def str(self, k, v):
        b = v.encode()
        self.kv.append((self._key(k), 8, struct.pack("<Q", len(b)) + b))

    def arr(self, k, item, fmt, values):
        body = struct.pack("<IQ", item, len(values)) + b"".join(struct.pack("<" + fmt, x) for x in values)
        self.kv.append((self._key(k), 9, body))

    def tensor(self, name, t, shape, raw):
        """shape as the checkpoint has it (the slowest first)."""
        self.tensors.append((name, GGML[t], list(reversed(shape)), bytes(raw)))

    def write(self, path, align=32):
        def s(x):
            b = x.encode()
            return struct.pack("<Q", len(b)) + b
        head = b"GGUF" + struct.pack("<IQQ", 3, len(self.tensors), len(self.kv))
        for k, t, body in self.kv:
            head += s(k) + struct.pack("<I", t) + body
        off = 0
        offs = []
        for name, t, dims, raw in self.tensors:
            offs.append(off)
            off += len(raw)
            off += -off % align
        for (name, t, dims, raw), o in zip(self.tensors, offs):
            head += s(name) + struct.pack("<I", len(dims)) + b"".join(struct.pack("<Q", d) for d in dims)
            head += struct.pack("<IQ", t, o)
        head += b"\0" * (-len(head) % align)
        with open(path, "wb") as f:
            f.write(head)
            for (name, t, dims, raw), o in zip(self.tensors, offs):
                f.write(raw)
                f.write(b"\0" * (-len(raw) % align))


def put(w, name, a, t):
    """The array a (float32) into the file as type t (a vector: f32; a
    matrix whose rows are no whole blocks of t: q8_0 or f16); returns the
    values it stands for, as float32 of a's shape."""
    a = np.ascontiguousarray(a, dtype=np.float32)
    if a.ndim < 2:
        t = "f32"
    elif t in QK and a.shape[-1] % QK[t] != 0:
        t = "q8_0" if a.shape[-1] % 32 == 0 else "f16"
    if t == "f32":
        raw = a.tobytes()
    elif t == "f16":
        raw = a.astype(np.float16).tobytes()
    elif t == "bf16":
        u = a.view(np.uint32).astype(np.uint64)
        raw = ((u + 0x7FFF + ((u >> 16) & 1)) >> 16).astype(np.uint16).tobytes()
    else:
        raw = quantize(a.reshape(-1, a.shape[-1]), t).tobytes()
    w.tensor(name, t, a.shape, raw)
    return dequantize(raw, t, a.size).reshape(a.shape)


def matrix_type(kind, gname, ftype):
    """The type of the matrix named gname of the GGUF file for ftype."""
    if ftype == "q4_k_m":
        if gname == "output.weight" or gname.endswith(("attn_v.weight", "ffn_down.weight")):
            return "q6_k"
        return "q4_k"
    if ftype == "qat":
        if "token_embd" in gname:
            return "q6_k"
        return "q4_0"
    return ftype


# ------------------------------------------------------------ the families


def unpermute(a, n_heads):
    """The rows of q or k as llama.cpp keeps them for its rotation of
    pairs: row 2 i + j of a head is row i + j * head_dim / 2."""
    rows, cols = a.shape
    return a.reshape(n_heads, 2, rows // n_heads // 2, cols).transpose(0, 2, 1, 3).reshape(rows, cols)


def permute(a, n_heads):
    rows, cols = a.shape
    return a.reshape(n_heads, rows // n_heads // 2, 2, cols).transpose(0, 2, 1, 3).reshape(rows, cols)


LAYER = {
    "input_layernorm.weight": "attn_norm.weight",
    "self_attn.q_proj.weight": "attn_q.weight",
    "self_attn.k_proj.weight": "attn_k.weight",
    "self_attn.v_proj.weight": "attn_v.weight",
    "self_attn.o_proj.weight": "attn_output.weight",
    "self_attn.gate_proj.weight": "attn_gate.weight",
    "self_attn.q_norm.weight": "attn_q_norm.weight",
    "self_attn.k_norm.weight": "attn_k_norm.weight",
    "post_attention_layernorm.weight": "post_attention_norm.weight",
    "pre_feedforward_layernorm.weight": "ffn_norm.weight",
    "post_feedforward_layernorm.weight": "post_ffw_norm.weight",
    "mlp.gate_proj.weight": "ffn_gate.weight",
    "mlp.up_proj.weight": "ffn_up.weight",
    "mlp.down_proj.weight": "ffn_down.weight",
    "per_layer_input_gate.weight": "inp_gate.weight",
    "per_layer_projection.weight": "proj.weight",
    "post_per_layer_input_norm.weight": "post_norm.weight",
    "layer_scalar": "layer_output_scale.weight",
}
TOP = {
    "embed_tokens.weight": "token_embd.weight",
    "norm.weight": "output_norm.weight",
    "embed_tokens_per_layer.weight": "per_layer_token_embd.weight",
    "per_layer_model_projection.weight": "per_layer_model_proj.weight",
    "per_layer_projection_norm.weight": "per_layer_proj_norm.weight",
}


def gguf_name(name):
    """The name in the GGUF file of the state's tensor name, or None."""
    if name == "lm_head.weight":
        return "output.weight"
    for pre in ("model.language_model.", "model."):
        if name.startswith(pre):
            rest = name[len(pre):]
            if rest.startswith("layers."):
                i, _, tail = rest[len("layers."):].partition(".")
                return f"blk.{i}.{LAYER[tail]}" if tail in LAYER else None
            return TOP.get(rest)
    return None


def gguf_file(kind, cfg, state, path, ftype):
    """Write the GGUF file of the model (kind, its settings cfg, its state:
    name -> float32 array) to path; the state the file stands for."""
    text = cfg
    if kind == "gemma4_unified":
        kind = "gemma4"
    w = Writer({"muse_glimmer": "muse-glimmer", "gemma4": "gemma4"}[kind])
    nl = text["num_hidden_layers"]
    types = text["layer_types"]
    w.u32("block_count", nl)
    w.u32("embedding_length", text["hidden_size"])
    w.u32("context_length", text.get("max_position_embeddings", 4096))
    w.u32("attention.head_count", text["num_attention_heads"])
    w.f32("attention.layer_norm_rms_epsilon", text["rms_norm_eps"])
    w.u32("attention.sliding_window", text["sliding_window"])
    w.arr("attention.sliding_window_pattern", 7, "?", [t == "sliding_attention" for t in types])
    if text.get("final_logit_softcapping"):
        w.f32("final_logit_softcapping", text["final_logit_softcapping"])
    back = {}
    tied = "lm_head.weight" not in state or kind == "gemma4"
    if kind == "muse_glimmer":
        hd = text["head_dim"]
        w.u32("feed_forward_length", text["intermediate_size"])
        w.u32("attention.head_count_kv", text["num_key_value_heads"])
        w.u32("attention.key_length", hd)
        w.u32("attention.value_length", hd)
        w.u32("rope.dimension_count", hd)
        w.f32("rope.freq_base", text["rope_parameters"]["rope_theta"])
        w.f32("rope.freq_base_swa", text["rope_parameters"]["rope_theta"])
        w.f32("logit_scale", text["output_multiplier"])
    else:
        hd_l, hd_g = text["head_dim"], text["global_head_dim"]
        nkv_l = text["num_key_value_heads"]
        nkv_g = text.get("num_global_key_value_heads") or nkv_l
        nshared = text.get("num_kv_shared_layers", 0)
        inter = text["intermediate_size"]
        if text.get("use_double_wide_mlp"):
            w.arr("feed_forward_length", 4, "I", [inter if i < nl - nshared else 2 * inter for i in range(nl)])
        else:
            w.u32("feed_forward_length", inter)
        if nkv_g != nkv_l:
            w.arr("attention.head_count_kv", 4, "I",
                  [nkv_l if t == "sliding_attention" else nkv_g for t in types])
        else:
            w.u32("attention.head_count_kv", nkv_l)
        w.u32("attention.key_length", hd_g)
        w.u32("attention.value_length", hd_g)
        w.u32("attention.key_length_swa", hd_l)
        w.u32("attention.value_length_swa", hd_l)
        w.u32("attention.shared_kv_layers", nshared)
        w.u32("embedding_length_per_layer_input", text.get("hidden_size_per_layer_input") or 0)
        rp = text["rope_parameters"]
        w.f32("rope.freq_base", rp["full_attention"]["rope_theta"])
        w.f32("rope.freq_base_swa", rp["sliding_attention"]["rope_theta"])
        w.u32("rope.dimension_count", hd_g)
        w.u32("rope.dimension_count_swa", hd_l)
        n_rot = int(hd_g * rp["full_attention"].get("partial_rotary_factor", 1.0) / 2)
        put(w, "rope_freqs.weight", np.array([1.0] * n_rot + [1e30] * (hd_g // 2 - n_rot), dtype=np.float32), "f32")
    for name, a in state.items():
        g = gguf_name(name)
        if g is None or (name == "lm_head.weight" and tied):
            continue
        a = np.asarray(a, dtype=np.float32)
        shift = 0.0
        if kind == "muse_glimmer":
            if name.endswith("layernorm.weight"):
                shift = 1.0
            if name.endswith("self_attn.q_proj.weight"):
                a = unpermute(a, text["num_attention_heads"])
            elif name.endswith("self_attn.k_proj.weight"):
                a = unpermute(a, text["num_key_value_heads"])
        if kind == "gemma4" and name.endswith("layer_scalar"):
            a = a.reshape(1)
        got = put(w, g, a + np.float32(shift), matrix_type(kind, g, ftype)) - np.float32(shift)
        if kind == "muse_glimmer":
            if name.endswith("self_attn.q_proj.weight"):
                got = permute(got, text["num_attention_heads"])
            elif name.endswith("self_attn.k_proj.weight"):
                got = permute(got, text["num_key_value_heads"])
            if name.endswith("self_attn.q_proj.weight"):
                # the scale of the queries as the weights of q_norm
                i = g.split(".")[1]
                put(w, f"blk.{i}.attn_q_norm.weight", np.full(text["head_dim"], text["qk_scale_factor"]), "f32")
                put(w, f"blk.{i}.attn_k_norm.weight", np.ones(text["head_dim"]), "f32")
        back[name] = got.reshape(np.asarray(state[name]).shape)
    w.write(path)
    return back


# ------------------------------------------------------- a tokenizer alone


def tokenizer_gguf(tok_json, path, pre="inkling2"):
    """A GGUF file with the tokenizer of tok_json in its settings and no
    tensors, as convert_hf_to_gguf.py writes them: tokens by their ids,
    their types (3 a special token, 4 another added one, 6 a byte of
    byte fallback, 1 the others) and the merges; byte-level (gpt2, with
    tokenizer.ggml.pre) when the pre-tokenizer is ByteLevel, else gemma4."""
    import json
    j = json.load(open(tok_json, encoding="utf-8"))
    vocab = dict(j["model"]["vocab"])
    types = {}
    for a in j.get("added_tokens", []):
        vocab[a["content"]] = a["id"]
        types[a["id"]] = 3 if a.get("special") else 4
    n = max(vocab.values()) + 1
    tokens = [""] * n
    for t, i in vocab.items():
        tokens[i] = t
    ttypes = []
    for i, t in enumerate(tokens):
        if i in types:
            ttypes.append(types[i])
        elif len(t) == 6 and t.startswith("<0x") and t.endswith(">"):
            ttypes.append(6)
        else:
            ttypes.append(1)
    merges = [m if isinstance(m, str) else m[0] + " " + m[1] for m in j["model"]["merges"]]
    byte_level = "ByteLevel" in json.dumps(j.get("pre_tokenizer"))
    w = Writer("muse-glimmer" if byte_level else "gemma4")
    w.str("tokenizer.ggml.model", "gpt2" if byte_level else "gemma4")
    if byte_level:
        w.str("tokenizer.ggml.pre", pre)

    def strs(key, values):
        body = struct.pack("<IQ", 8, len(values)) + b"".join(
            struct.pack("<Q", len(v.encode())) + v.encode() for v in values)
        w.kv.append((key, 9, body))
    strs("tokenizer.ggml.tokens", tokens)
    w.arr("tokenizer.ggml.token_type", 5, "i", ttypes)
    strs("tokenizer.ggml.merges", merges)
    w.write(path)


if __name__ == "__main__":
    import sys
    if len(sys.argv) >= 4 and sys.argv[1] == "--tokenizer":
        tokenizer_gguf(sys.argv[2], sys.argv[3], *sys.argv[4:5])
    else:
        print("gguf_model.py --tokenizer TOKENIZER_JSON OUT.gguf [PRE]: the tokenizer alone as a GGUF file")
        sys.exit(2)
