#!/usr/bin/env python3
"""
Reference for gemma_inference.al and gemma_inference_vec.al: the same
arithmetic, statement by statement, in Python.

Usage:
  python3 gemma_mock_weights.py --output /tmp/gemma_mock.bin
  python3 gemma_reference.py /tmp/gemma_mock.bin [prompt_text]
  python3 gemma_reference.py --trace /tmp/gemma_mock.bin [prompt_text]
  python3 gemma_reference.py --kernels [--trace] /tmp/gemma_mock.bin [prompt_text]

With --kernels it is the reference for gemma_inference_vec.al, the copy
of the program that computes with the vector kernels: where that program
calls a kernel, this one calls the function of the same name in
selfhost/tests/vec_reference.py, which defines what a kernel computes
(4-byte floats, added in the order of the kernels).

Without --trace it prints what gemma_inf prints for the same arguments.
With --trace it prints one line for every forward pass instead of the
output text: the position, the token that went in, the token that came
out and a checksum of the 4-byte patterns of all logits.

A Python float is the double the compiled program computes with, and
the operations are written in the order of the alang source, so the
numbers are the same bit for bit.  A float literal is made the way the
compiled program makes it (whole part + fraction digits / power of ten),
a store into a vector rounds to a 4-byte float, and a weight is a bf16:
the upper 2 bytes of a 4-byte float.
"""
import math
import os
import struct
import sys

# True with --kernels; vk is then selfhost/tests/vec_reference.py.
KERNELS = False
vk = None


def lit(text):
    """The double of a float literal, as rt.make_f64 makes it."""
    whole, _, frac = text.partition(".")
    v = float(int(whole))
    if frac and int(frac) > 0:
        v = v + float(int(frac)) / float(10 ** len(frac))
    return v


def f32(v):
    """A double rounded to a 4-byte float, as __mem_store_f32 stores it."""
    return struct.unpack("<f", struct.pack("<f", v))[0]


def f32_bits(v):
    return struct.unpack("<I", struct.pack("<f", v))[0]


class Model:
    def __init__(self, path):
        data = open(path, "rb").read()
        self.data = data
        head = struct.unpack("<11q", data[:88])
        self.nt = head[1]
        self.hidden = head[2]
        self.n_layers = head[3]
        self.n_heads = head[4]
        self.n_kv_heads = head[5]
        self.head_dim = head[6]
        self.vocab = head[7]
        self.inter = head[8]
        self.offsets = struct.unpack("<%dq" % self.nt, data[88:88 + self.nt * 8])
        self.q_dim = self.n_heads * self.head_dim
        self.kv_dim = self.n_kv_heads * self.head_dim

    def weight(self, tensor, index):
        """__mem_load_bf16(get_tensor(meta, tensor) + index * 2)"""
        off = self.offsets[tensor] + index * 2
        bits = (self.data[off] | (self.data[off + 1] << 8)) << 16
        return struct.unpack("<f", struct.pack("<I", bits))[0]


def inv_sqrt(s):
    if KERNELS:
        # 1.0 / __fsqrt(s)
        return lit("1.0") / math.sqrt(s)
    y = lit("1.0")
    if s > lit("1.0"):
        y = s
    for _ in range(40):
        y = lit("0.5") * (y + s / y)
    return lit("1.0") / y


def rmsnorm(m, x, tensor, n):
    eps = lit("0.000001")
    if KERNELS:
        sum_sq = vk.vec_sumsq_f32(x[:n])
        nf = float(n)
        mean = sum_sq / nf
        s = mean + eps
        guess = inv_sqrt(s)
        out = [m.weight(tensor, i) for i in range(n)]
        out = vk.vec_mul_f32(out, x[:n])
        return vk.vec_scale_f32(out, guess)
    sum_sq = lit("0.0")
    for i in range(n):
        val = x[i]
        sum_sq = sum_sq + val * val
    nf = float(n)
    mean = sum_sq / nf
    s = mean + eps
    guess = inv_sqrt(s)
    out = [0.0] * n
    for i in range(n):
        val = x[i]
        w = m.weight(tensor, i)
        out[i] = f32(val * guess * w)
    return out


def matvec(m, tensor, x, rows, cols):
    if KERNELS:
        return [vk.vec_dot_f32([m.weight(tensor, i * cols + p) for p in range(cols)], x[:cols])
                for i in range(rows)]
    y = [0.0] * rows
    for i in range(rows):
        total = lit("0.0")
        for p in range(cols):
            av = m.weight(tensor, i * cols + p)
            xv = x[p]
            total = total + av * xv
        y[i] = f32(total)
    return y


def gelu(x):
    x2 = x * x
    x3 = x2 * x
    inner = lit("0.797885") * (x + lit("0.044715") * x3)
    if inner > lit("3.0"):
        tanh_val = lit("1.0")
    elif inner < 0.0 - lit("3.0"):
        tanh_val = 0.0 - lit("1.0")
    else:
        i2 = inner * inner
        i3 = i2 * inner
        i5 = i3 * i2
        tanh_val = inner - i3 / lit("3.0") + i5 / lit("5.0")
    return lit("0.5") * x * (lit("1.0") + tanh_val)


def argmax(arr, n):
    if KERNELS:
        return vk.vec_argmax_f32(arr[:n])
    best_idx = 0
    best_val = arr[0]
    for i in range(1, n):
        val = arr[i]
        if val > best_val:
            best_val = val
            best_idx = i
    return best_idx


def vec_add(y, x, n):
    if KERNELS:
        y[:n] = vk.vec_add_f32(y[:n], x[:n])
        return
    for i in range(n):
        y[i] = f32(y[i] + x[i])


def logit_softcap(logits, n, cap):
    for i in range(n):
        val = logits[i]
        scaled = val / cap
        if scaled > lit("3.0"):
            capped = lit("1.0")
        elif scaled < 0.0 - lit("3.0"):
            capped = 0.0 - lit("1.0")
        else:
            s2 = scaled * scaled
            s3 = s2 * scaled
            s5 = s3 * s2
            capped = scaled - s3 / lit("3.0") + s5 / lit("5.0")
        logits[i] = f32(capped * cap)


def softmax(arr, n):
    if KERNELS:
        max_val = vk.vec_max_f32(arr[:n])
        for i in range(n):
            val = arr[i]
            diff = val - max_val
            if diff < 0.0 - lit("10.0"):
                ex = lit("0.0")
            else:
                d2 = diff * diff
                d3 = d2 * diff
                d4 = d3 * diff
                ex = (lit("1.0") + diff + d2 / lit("2.0") + d3 / lit("6.0")
                      + d4 / lit("24.0"))
            arr[i] = f32(ex)
        total = vk.vec_sum_f32(arr[:n])
        if total > lit("0.0"):
            arr[:n] = vk.vec_scale_f32(arr[:n], lit("1.0") / total)
        return
    max_val = arr[0]
    for i in range(1, n):
        val = arr[i]
        if val > max_val:
            max_val = val
    total = lit("0.0")
    for i in range(n):
        val = arr[i]
        diff = val - max_val
        if diff < 0.0 - lit("10.0"):
            ex = lit("0.0")
        else:
            d2 = diff * diff
            d3 = d2 * diff
            d4 = d3 * diff
            ex = (lit("1.0") + diff + d2 / lit("2.0") + d3 / lit("6.0")
                  + d4 / lit("24.0"))
        arr[i] = f32(ex)
        total = total + ex
    if total > lit("0.0"):
        for i in range(n):
            val = arr[i]
            arr[i] = f32(val / total)


def apply_rope(x, base, pos, head_dim, theta):
    half = head_dim // 2
    for i in range(half):
        freq = lit("1.0")
        for _ in range(i):
            freq = freq / theta
        posf = float(pos)
        angle = posf * freq
        a2 = angle * angle
        a4 = a2 * a2
        cos_val = lit("1.0") - a2 / lit("2.0") + a4 / lit("24.0")
        a3 = a2 * angle
        a5 = a4 * angle
        sin_val = angle - a3 / lit("6.0") + a5 / lit("120.0")
        x0 = x[base + i]
        x1 = x[base + i + half]
        x[base + i] = f32(x0 * cos_val - x1 * sin_val)
        x[base + i + half] = f32(x0 * sin_val + x1 * cos_val)


def attention_compute(m, q, k_cache, v_cache, pos):
    head_dim = m.head_dim
    hdim_f = float(head_dim)
    scale = inv_sqrt(hdim_f)
    attn_out = [0.0] * m.q_dim
    for h in range(m.n_heads):
        kv_h = h * m.n_kv_heads // m.n_heads
        q_off = h * head_dim
        scores = [0.0] * (pos + 1)
        if KERNELS:
            for p in range(pos + 1):
                k_off = (p * m.n_kv_heads + kv_h) * head_dim
                dot = vk.vec_dot_f32(q[q_off:q_off + head_dim], k_cache[k_off:k_off + head_dim])
                scores[p] = f32(dot * scale)
            softmax(scores, pos + 1)
            out = vk.vec_fill_f32(head_dim, lit("0.0"))
            for p in range(pos + 1):
                v_off = (p * m.n_kv_heads + kv_h) * head_dim
                out = vk.vec_axpy_f32(out, scores[p], v_cache[v_off:v_off + head_dim])
            attn_out[h * head_dim:(h + 1) * head_dim] = out
            continue
        for p in range(pos + 1):
            k_off = (p * m.n_kv_heads + kv_h) * head_dim
            dot = lit("0.0")
            for d in range(head_dim):
                qv = q[q_off + d]
                kv = k_cache[k_off + d]
                dot = dot + qv * kv
            scores[p] = f32(dot * scale)
        softmax(scores, pos + 1)
        out_off = h * head_dim
        for d2 in range(head_dim):
            acc = lit("0.0")
            for p in range(pos + 1):
                v_off = (p * m.n_kv_heads + kv_h) * head_dim
                sv = scores[p]
                vv = v_cache[v_off + d2]
                acc = acc + sv * vv
            attn_out[out_off + d2] = f32(acc)
    return attn_out


def mlp_compute(m, x, base, normed):
    gate_buf = matvec(m, base + 6, normed, m.inter, m.hidden)
    up_buf = matvec(m, base + 7, normed, m.inter, m.hidden)
    if KERNELS:
        for i in range(m.inter):
            gate_buf[i] = f32(gelu(gate_buf[i]))
        gate_buf = vk.vec_mul_f32(gate_buf, up_buf)
        down_out = matvec(m, base + 8, gate_buf, m.hidden, m.inter)
        vec_add(x, down_out, m.hidden)
        return
    for i in range(m.inter):
        gv = gate_buf[i]
        uv = up_buf[i]
        act = gelu(gv)
        gate_buf[i] = f32(act * uv)
    down_out = matvec(m, base + 8, gate_buf, m.hidden, m.inter)
    vec_add(x, down_out, m.hidden)


def forward_layer(m, x, layer, pos, kv_k, kv_v):
    base = 3 + layer * 9
    normed = rmsnorm(m, x, base, m.hidden)
    q_buf = matvec(m, base + 1, normed, m.q_dim, m.hidden)
    k_buf = matvec(m, base + 2, normed, m.kv_dim, m.hidden)
    v_buf = matvec(m, base + 3, normed, m.kv_dim, m.hidden)
    theta = lit("10000.0")
    for h in range(m.n_heads):
        apply_rope(q_buf, h * m.head_dim, pos, m.head_dim, theta)
    for h in range(m.n_kv_heads):
        apply_rope(k_buf, h * m.head_dim, pos, m.head_dim, theta)
    kv_k.extend(k_buf)
    kv_v.extend(v_buf)
    attn_out = attention_compute(m, q_buf, kv_k, kv_v, pos)
    o_buf = matvec(m, base + 4, attn_out, m.hidden, m.q_dim)
    vec_add(x, o_buf, m.hidden)
    normed = rmsnorm(m, x, base + 5, m.hidden)
    mlp_compute(m, x, base, normed)


class Run:
    def __init__(self, model, trace):
        self.m = model
        self.trace = trace
        self.kv_k = [[] for _ in range(model.n_layers)]
        self.kv_v = [[] for _ in range(model.n_layers)]

    def forward(self, token, pos):
        m = self.m
        x = [f32(m.weight(0, token * m.hidden + i)) for i in range(m.hidden)]
        for layer in range(m.n_layers):
            forward_layer(m, x, layer, pos, self.kv_k[layer], self.kv_v[layer])
        normed = rmsnorm(m, x, 1, m.hidden)
        logits = matvec(m, 2, normed, m.vocab, m.hidden)
        logit_softcap(logits, m.vocab, lit("30.0"))
        out = argmax(logits, m.vocab)
        if self.trace:
            ck = 0
            for v in logits:
                ck = (ck * 31 + f32_bits(v)) % 1000000007
            print("pos %d in %d out %d logits %d" % (pos, token, out, ck))
        return out


def main():
    global KERNELS, vk
    args = sys.argv[1:]
    trace = False
    while args and args[0] in ("--trace", "--kernels"):
        if args[0] == "--trace":
            trace = True
        else:
            KERNELS = True
        args = args[1:]
    name = "gemma_inf"
    if KERNELS:
        here = os.path.dirname(os.path.abspath(__file__))
        sys.path.insert(0, os.path.join(here, "..", "..", "..", "..", "selfhost", "tests"))
        sys.dont_write_bytecode = True
        import vec_reference
        vk = vec_reference
        name = "gemma_vec"
        print("Gemma-4-E4B Inference Engine (alang, vector kernels)")
    else:
        print("Gemma-4-E4B Inference Engine (alang)")
    if len(args) < 1:
        print("Usage: %s <weights.bin> [prompt] [trace]" % name)
        print("Mock: python3 gemma_mock_weights.py --output /tmp/gemma_mock.bin")
        return 1
    print("Loading model...")
    m = Model(args[0])
    print("Model loaded!")
    print("  Hidden: %d\n" % m.hidden)
    print("  Layers: %d\n" % m.n_layers)
    print("  Vocab: %d\n" % m.vocab)
    bos = 2
    eos = 1
    tokens = [bos]
    if len(args) > 1:
        for ch in args[1].encode():
            if len(tokens) < 255:
                tokens.append(ch)
    print("Tokens: %d\n" % len(tokens))
    print("Output:")
    run = Run(m, trace)
    pos = 0
    for tok in tokens:
        run.forward(tok, pos)
        pos += 1
    cur = run.forward(tokens[-1], pos)
    pos += 1
    text = bytearray()
    gen = 0
    while gen < 50:
        if cur == eos:
            break
        if cur < 256:
            if cur >= 32:
                text.append(cur)
        else:
            text.extend(b"[T%d\n]" % cur)
        cur = run.forward(cur, pos)
        pos += 1
        gen += 1
    sys.stdout.flush()
    if not trace:
        sys.stdout.buffer.write(bytes(text))
    sys.stdout.buffer.write(b"\n")
    print("Done.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
