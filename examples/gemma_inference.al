// Gemma-4-E4B Inference Engine in alang
// Full transformer forward pass with greedy token generation
//
// Architecture:
//   - N transformer layers (alternating sliding/full attention)
//   - GQA attention with RoPE
//   - GELU MLP, RMSNorm, logit softcapping
//
// Usage:
//   python3 gemma_mock_weights.py --output /tmp/gemma_mock.bin
//   parser gemma_inference.al gemma_inf.dfasm
//   dfvm-as gemma_inf.dfasm gemma_inf --exec
//   ./gemma_inf /tmp/gemma_mock.bin [prompt_text] [trace]
//
// With a third argument the program prints one line for every forward
// pass instead of the output text: the position, the token that went in,
// the token that came out and a checksum of all logits.
// gemma_reference.py does the same arithmetic in Python and prints the
// same lines:
//   ./gemma_inf /tmp/gemma_mock.bin hello trace > a.txt
//   python3 gemma_reference.py --trace /tmp/gemma_mock.bin hello > b.txt
//   cmp a.txt b.txt

// === Syscall constants (macOS aarch64) ===
let SC_WRITE: i64 = 4
let SC_READ: i64 = 3
let SC_OPEN: i64 = 5
let SC_CLOSE: i64 = 6

// === Syscall wrappers ===
fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(SC_WRITE, fd, buf, len)
}
fn sys_read(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(SC_READ, fd, buf, len)
}
fn sys_open(path: i64, flags: i64, mode: i64) (r: i64) {
    mut r = __syscall(SC_OPEN, path, flags, mode)
}
fn sys_close(fd: i64) (r: i64) {
    mut r = __syscall(SC_CLOSE, fd)
}

// === Print helpers ===
fn print_str(s: i64) (r: i64) {
    let len: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    mut r = sys_write(1, s, len)
}

fn print_line(s: i64) (r: i64) {
    mut r = print_str(s)
    let nl: i64 = 0
    mut nl = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    mut r = sys_write(1, nl, 1)
}

// The digits of n.
fn print_num(n: i64) (r: i64) {
    let buf: i64 = 0
    mut buf = __malloc(32)
    let i: i64 = 30
    mut i = 30
    let neg: i64 = 0
    mut neg = 0
    if n < 0 {
        mut neg = 1
        mut n = 0 - n
    }
    mut i = 29
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 28
    }
    while n > 0 {
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
        mut i = i - 1
    }
    if neg == 1 {
        __byte_store(buf, i, 45)
        mut i = i - 1
    }
    mut r = sys_write(1, buf + i + 1, 29 - i)
}

// The digits of n and a newline.
fn print_int(n: i64) (r: i64) {
    mut r = print_num(n)
    mut r = print_char(10)
}

fn print_char(c: i64) (r: i64) {
    let buf: i64 = 0
    mut buf = __malloc(2)
    __byte_store(buf, 0, c)
    __byte_store(buf, 1, 0)
    mut r = sys_write(1, buf, 1)
}




// === Core ML Operations ===
//
// The weights of the file are bf16: 2 bytes each, read with
// __mem_load_bf16.  Every vector the program computes (activations,
// scores, the key and value cache, logits) is an array of 4-byte floats,
// read with __mem_load_f32 and written with __mem_store_f32.

// 1 / sqrt(s) for s > 0.  Newton's iteration for the square root,
// y = (y + s / y) / 2, comes closer from any positive start; the
// iteration for the inverse root that stood here, g = g * (1.5 - 0.5 * s * g * g)
// from g = 1, only does for s below 3 and gave an infinity for a head
// dimension of 16.
fn inv_sqrt(s: f64) (r: f64) {
    let y: f64 = 1.0
    if s > 1.0 {
        mut y = s
    }
    let j: i64 = 0
    mut j = 0
    while j < 40 {
        mut y = 0.5 * (y + s / y)
        mut j = j + 1
    }
    mut r = 1.0 / y
}

fn rmsnorm(x: i64, weight: i64, out: i64, n: i64) (r: i64) {
    let eps: f64 = 0.000001
    let sum_sq: f64 = 0.0
    let i: i64 = 0
    mut i = 0
    while i < n {
        let val: f64 = 0.0
        mut val = __mem_load_f32(x + i * 4)
        mut sum_sq = sum_sq + val * val
        mut i = i + 1
    }
    let nf: f64 = 0.0
    mut nf = n
    let mean: f64 = 0.0
    mut mean = sum_sq / nf
    let s: f64 = 0.0
    mut s = mean + eps
    let guess: f64 = 0.0
    mut guess = inv_sqrt(s)
    mut i = 0
    while i < n {
        let val: f64 = 0.0
        mut val = __mem_load_f32(x + i * 4)
        let w: f64 = 0.0
        mut w = __mem_load_bf16(weight + i * 2)
        mut r = __mem_store_f32(out + i * 4, val * guess * w)
        mut i = i + 1
    }
    mut r = 0
}

fn matvec(a: i64, x: i64, y: i64, m: i64, k: i64) (r: i64) {
    let i: i64 = 0
    mut i = 0
    while i < m {
        let sum: f64 = 0.0
        let p: i64 = 0
        mut p = 0
        while p < k {
            let av: f64 = 0.0
            mut av = __mem_load_bf16(a + (i * k + p) * 2)
            let xv: f64 = 0.0
            mut xv = __mem_load_f32(x + p * 4)
            mut sum = sum + av * xv
            mut p = p + 1
        }
        mut r = __mem_store_f32(y + i * 4, sum)
        mut i = i + 1
    }
    mut r = 0
}

fn gelu(x: f64) (r: f64) {
    let x2: f64 = 0.0
    mut x2 = x * x
    let x3: f64 = 0.0
    mut x3 = x2 * x
    let inner: f64 = 0.0
    mut inner = 0.797885 * (x + 0.044715 * x3)
    let tanh_val: f64 = 0.0
    if inner > 3.0 {
        mut tanh_val = 1.0
    } else {
        if inner < 0 - 3.0 {
            mut tanh_val = 0 - 1.0
        } else {
            let i2: f64 = 0.0
            mut i2 = inner * inner
            let i3: f64 = 0.0
            mut i3 = i2 * inner
            let i5: f64 = 0.0
            mut i5 = i3 * i2
            mut tanh_val = inner - i3 / 3.0 + i5 / 5.0
        }
    }
    mut r = 0.5 * x * (1.0 + tanh_val)
}

fn argmax(arr: i64, n: i64) (r: i64) {
    let best_idx: i64 = 0
    mut best_idx = 0
    let best_val: f64 = 0.0
    mut best_val = __mem_load_f32(arr)
    let i: i64 = 1
    mut i = 1
    while i < n {
        let val: f64 = 0.0
        mut val = __mem_load_f32(arr + i * 4)
        if val > best_val {
            mut best_val = val
            mut best_idx = i
        }
        mut i = i + 1
    }
    mut r = best_idx
}

fn embedding_lookup(table: i64, token_id: i64, out: i64, hidden: i64) (r: i64) {
    let src: i64 = 0
    mut src = table + token_id * hidden * 2
    let i: i64 = 0
    mut i = 0
    while i < hidden {
        mut r = __mem_store_f32(out + i * 4, __mem_load_bf16(src + i * 2))
        mut i = i + 1
    }
    mut r = 0
}

fn vec_add(y: i64, x: i64, n: i64) (r: i64) {
    let i: i64 = 0
    mut i = 0
    while i < n {
        let yv: f64 = 0.0
        mut yv = __mem_load_f32(y + i * 4)
        let xv: f64 = 0.0
        mut xv = __mem_load_f32(x + i * 4)
        mut r = __mem_store_f32(y + i * 4, yv + xv)
        mut i = i + 1
    }
    mut r = 0
}

fn logit_softcap(logits: i64, n: i64, cap: f64) (r: i64) {
    let i: i64 = 0
    mut i = 0
    while i < n {
        let val: f64 = 0.0
        mut val = __mem_load_f32(logits + i * 4)
        let scaled: f64 = 0.0
        mut scaled = val / cap
        let capped: f64 = 0.0
        if scaled > 3.0 {
            mut capped = 1.0
        } else {
            if scaled < 0 - 3.0 {
                mut capped = 0 - 1.0
            } else {
                let s2: f64 = 0.0
                mut s2 = scaled * scaled
                let s3: f64 = 0.0
                mut s3 = s2 * scaled
                let s5: f64 = 0.0
                mut s5 = s3 * s2
                mut capped = scaled - s3 / 3.0 + s5 / 5.0
            }
        }
        mut r = __mem_store_f32(logits + i * 4, capped * cap)
        mut i = i + 1
    }
    mut r = 0
}

fn softmax(arr: i64, n: i64) (r: i64) {
    let max_val: f64 = 0.0
    mut max_val = __mem_load_f32(arr)
    let i: i64 = 1
    mut i = 1
    while i < n {
        let val: f64 = 0.0
        mut val = __mem_load_f32(arr + i * 4)
        if val > max_val {
            mut max_val = val
        }
        mut i = i + 1
    }
    let sum: f64 = 0.0
    mut i = 0
    while i < n {
        let val: f64 = 0.0
        mut val = __mem_load_f32(arr + i * 4)
        let diff: f64 = 0.0
        mut diff = val - max_val
        let ex: f64 = 0.0
        if diff < 0 - 10.0 {
            mut ex = 0.0
        } else {
            let d2: f64 = 0.0
            mut d2 = diff * diff
            let d3: f64 = 0.0
            mut d3 = d2 * diff
            let d4: f64 = 0.0
            mut d4 = d3 * diff
            mut ex = 1.0 + diff + d2 / 2.0 + d3 / 6.0 + d4 / 24.0
        }
        mut r = __mem_store_f32(arr + i * 4, ex)
        mut sum = sum + ex
        mut i = i + 1
    }
    if sum > 0.0 {
        mut i = 0
        while i < n {
            let val: f64 = 0.0
            mut val = __mem_load_f32(arr + i * 4)
            mut r = __mem_store_f32(arr + i * 4, val / sum)
            mut i = i + 1
        }
    }
    mut r = 0
}

fn apply_rope(x: i64, pos: i64, head_dim: i64, theta: f64) (r: i64) {
    let half: i64 = 0
    mut half = head_dim / 2
    let i: i64 = 0
    mut i = 0
    while i < half {
        let freq: f64 = 0.0
        mut freq = 1.0
        let j: i64 = 0
        mut j = 0
        while j < i {
            mut freq = freq / theta
            mut j = j + 1
        }
        let angle: f64 = 0.0
        let posf: f64 = 0.0
        mut posf = pos
        mut angle = posf * freq
        let a2: f64 = 0.0
        mut a2 = angle * angle
        let a4: f64 = 0.0
        mut a4 = a2 * a2
        let cos_val: f64 = 0.0
        mut cos_val = 1.0 - a2 / 2.0 + a4 / 24.0
        let a3: f64 = 0.0
        mut a3 = a2 * angle
        let a5: f64 = 0.0
        mut a5 = a4 * angle
        let sin_val: f64 = 0.0
        mut sin_val = angle - a3 / 6.0 + a5 / 120.0
        let x0: f64 = 0.0
        mut x0 = __mem_load_f32(x + i * 4)
        let x1: f64 = 0.0
        mut x1 = __mem_load_f32(x + (i + half) * 4)
        mut r = __mem_store_f32(x + i * 4, x0 * cos_val - x1 * sin_val)
        mut r = __mem_store_f32(x + (i + half) * 4, x0 * sin_val + x1 * cos_val)
        mut i = i + 1
    }
    mut r = 0
}

// === Model loading ===
fn load_model(path: i64) (r: i64) {
    let fd: i64 = 0
    mut fd = sys_open(path, 0, 0)
    if fd < 0 {
        mut r = 0 - 1
    } else {
        let header: i64 = 0
        mut header = __malloc(88)
        let nread: i64 = 0
        mut nread = sys_read(fd, header, 88)
        if nread < 88 {
            mut r = sys_close(fd)
            mut r = 0 - 1
        } else {
            let nt: i64 = 0
            mut nt = __mem_load(header + 8)
            let off_table: i64 = 0
            mut off_table = __malloc(nt * 8)
            mut nread = sys_read(fd, off_table, nt * 8)
            let buf: i64 = 0
            mut buf = __malloc(8000000)
            mut nread = sys_read(fd, buf, 8000000)
            mut r = sys_close(fd)
            let meta: i64 = 0
            mut meta = __malloc(24)
            mut r = __mem_store(meta, header)
            mut r = __mem_store(meta + 8, off_table)
            mut r = __mem_store(meta + 16, buf)
            mut r = meta
        }
    }
}

fn get_tensor(meta: i64, idx: i64) (r: i64) {
    let off_table: i64 = 0
    mut off_table = __mem_load(meta + 8)
    let file_off: i64 = 0
    mut file_off = __mem_load(off_table + idx * 8)
    let header: i64 = 0
    mut header = __mem_load(meta)
    let nt: i64 = 0
    mut nt = __mem_load(header + 8)
    let data_start: i64 = 0
    mut data_start = 88 + nt * 8
    let rel_off: i64 = 0
    mut rel_off = file_off - data_start
    let buf: i64 = 0
    mut buf = __mem_load(meta + 16)
    mut r = buf + rel_off
}

// === Attention ===
// === Transformer Layer ===
// Attention computation (split from forward_layer to reduce live variables)
fn attention_compute(q: i64, k_cache: i64, v_cache: i64, pos: i64, n_heads: i64, n_kv_heads: i64, head_dim: i64, attn_out: i64) (r: i64) {
    let hdim_f: f64 = 0.0
    mut hdim_f = head_dim
    let scale: f64 = 0.0
    mut scale = inv_sqrt(hdim_f)

    let h: i64 = 0
    mut h = 0
    while h < n_heads {
        let kv_h: i64 = 0
        mut kv_h = h * n_kv_heads / n_heads
        let q_off: i64 = 0
        mut q_off = q + h * head_dim * 4
        let scores: i64 = 0
        mut scores = __malloc((pos + 1) * 4)
        let p: i64 = 0
        mut p = 0
        while p <= pos {
            let k_off: i64 = 0
            mut k_off = k_cache + (p * n_kv_heads + kv_h) * head_dim * 4
            let dot: f64 = 0.0
            let d: i64 = 0
            mut d = 0
            while d < head_dim {
                let qv: f64 = 0.0
                mut qv = __mem_load_f32(q_off + d * 4)
                let kv: f64 = 0.0
                mut kv = __mem_load_f32(k_off + d * 4)
                mut dot = dot + qv * kv
                mut d = d + 1
            }
            mut r = __mem_store_f32(scores + p * 4, dot * scale)
            mut p = p + 1
        }
        mut r = softmax(scores, pos + 1)
        let out_off: i64 = 0
        mut out_off = attn_out + h * head_dim * 4
        let d2: i64 = 0
        mut d2 = 0
        while d2 < head_dim {
            let acc: f64 = 0.0
            mut p = 0
            while p <= pos {
                let v_off: i64 = 0
                mut v_off = v_cache + (p * n_kv_heads + kv_h) * head_dim * 4
                let sv: f64 = 0.0
                mut sv = __mem_load_f32(scores + p * 4)
                let vv: f64 = 0.0
                mut vv = __mem_load_f32(v_off + d2 * 4)
                mut acc = acc + sv * vv
                mut p = p + 1
            }
            mut r = __mem_store_f32(out_off + d2 * 4, acc)
            mut d2 = d2 + 1
        }
        mut h = h + 1
    }
    mut r = 0
}

// MLP computation (split from forward_layer)
fn mlp_compute(x: i64, meta: i64, base: i64, normed: i64, hidden: i64, inter: i64) (r: i64) {
    let gate_w: i64 = 0
    mut gate_w = get_tensor(meta, base + 6)
    let up_w: i64 = 0
    mut up_w = get_tensor(meta, base + 7)
    let down_w: i64 = 0
    mut down_w = get_tensor(meta, base + 8)
    let gate_buf: i64 = 0
    mut gate_buf = __malloc(inter * 4)
    let up_buf: i64 = 0
    mut up_buf = __malloc(inter * 4)
    mut r = matvec(gate_w, normed, gate_buf, inter, hidden)
    mut r = matvec(up_w, normed, up_buf, inter, hidden)
    let i2: i64 = 0
    mut i2 = 0
    while i2 < inter {
        let gv: f64 = 0.0
        mut gv = __mem_load_f32(gate_buf + i2 * 4)
        let uv: f64 = 0.0
        mut uv = __mem_load_f32(up_buf + i2 * 4)
        let act: f64 = 0.0
        mut act = gelu(gv)
        mut r = __mem_store_f32(gate_buf + i2 * 4, act * uv)
        mut i2 = i2 + 1
    }
    let down_out: i64 = 0
    mut down_out = __malloc(hidden * 4)
    mut r = matvec(down_w, gate_buf, down_out, hidden, inter)
    mut r = vec_add(x, down_out, hidden)
    mut r = 0
}

// Forward layer (simplified - uses split functions)
// Config struct: [meta, hidden, n_layers, n_heads, n_kv_heads, head_dim, q_dim, kv_dim, inter, vocab, trace, checksum]
// All stored as i64 at offsets 0, 8, 16, 24, 32, 40, 48, 56, 64, 72, 80, 88
// (trace is 1 when the trace was asked for; checksum is that of the logits
// of the last forward pass)

fn cfg_get(c: i64, idx: i64) (r: i64) {
    mut r = __mem_load(c + idx * 8)
}

fn cfg_set(c: i64, idx: i64, val: i64) (r: i64) {
    mut r = __mem_store(c + idx * 8, val)
}

// Attention phase (reduced params using config struct)
// Compute RMSNorm for a layer
// Attention phase: RoPE + KV cache + attention
fn attn_phase(q_buf: i64, k_buf: i64, v_buf: i64, kv_k: i64, kv_v: i64, pos: i64, c: i64) (r: i64) {
    let n_heads: i64 = 0
    mut n_heads = __mem_load(c + 24)
    let n_kv_heads: i64 = 0
    mut n_kv_heads = __mem_load(c + 32)
    let head_dim: i64 = 0
    mut head_dim = __mem_load(c + 40)
    let q_dim: i64 = 0
    mut q_dim = __mem_load(c + 48)
    let kv_dim: i64 = 0
    mut kv_dim = __mem_load(c + 56)
    let h: i64 = 0
    mut h = 0
    while h < n_heads {
        mut r = apply_rope(q_buf + h * head_dim * 4, pos, head_dim, 10000.0)
        mut h = h + 1
    }
    mut h = 0
    while h < n_kv_heads {
        mut r = apply_rope(k_buf + h * head_dim * 4, pos, head_dim, 10000.0)
        mut h = h + 1
    }
    let cache_off: i64 = 0
    mut cache_off = pos * kv_dim * 4
    let i: i64 = 0
    mut i = 0
    while i < kv_dim {
        mut r = __mem_store_f32(kv_k + cache_off + i * 4, __mem_load_f32(k_buf + i * 4))
        mut r = __mem_store_f32(kv_v + cache_off + i * 4, __mem_load_f32(v_buf + i * 4))
        mut i = i + 1
    }
    let attn_out: i64 = 0
    mut attn_out = __malloc(q_dim * 4)
    mut r = attention_compute(q_buf, kv_k, kv_v, pos, n_heads, n_kv_heads, head_dim, attn_out)
    mut r = attn_out
}

fn fl_rmsnorm(x: i64, c: i64, base_ptr: i64) (r: i64) {
    let ln1_w: i64 = 0
    mut ln1_w = get_tensor(__mem_load(c), __mem_load(base_ptr))
    let hidden: i64 = 0
    mut hidden = __mem_load(c + 8)
    let normed: i64 = 0
    mut normed = __malloc(hidden * 4)
    mut r = rmsnorm(x, ln1_w, normed, hidden)
    mut r = normed
}

// Q/K/V projections
fn fl_qkv(normed: i64, c: i64, base_ptr: i64, q_buf: i64, k_buf: i64, v_buf: i64) (r: i64) {
    let meta: i64 = 0
    mut meta = __mem_load(c)
    let hidden: i64 = 0
    mut hidden = __mem_load(c + 8)
    let q_dim: i64 = 0
    mut q_dim = __mem_load(c + 48)
    let kv_dim: i64 = 0
    mut kv_dim = __mem_load(c + 56)
    let base: i64 = 0
    mut base = __mem_load(base_ptr)
    // Q
    let q_w: i64 = 0
    mut q_w = get_tensor(meta, base + 1)
    mut r = matvec(q_w, normed, q_buf, q_dim, hidden)
    // K
    let k_w: i64 = 0
    mut k_w = get_tensor(meta, base + 2)
    mut r = matvec(k_w, normed, k_buf, kv_dim, hidden)
    // V
    let v_w: i64 = 0
    mut v_w = get_tensor(meta, base + 3)
    mut r = matvec(v_w, normed, v_buf, kv_dim, hidden)
    mut r = 0
}

// Output projection + residual
fn fl_output(x: i64, attn_out: i64, c: i64, base_ptr: i64) (r: i64) {
    let meta: i64 = 0
    mut meta = __mem_load(c)
    let hidden: i64 = 0
    mut hidden = __mem_load(c + 8)
    let q_dim: i64 = 0
    mut q_dim = __mem_load(c + 48)
    let o_w: i64 = 0
    mut o_w = get_tensor(meta, __mem_load(base_ptr) + 4)
    let o_buf: i64 = 0
    mut o_buf = __malloc(hidden * 4)
    mut r = matvec(o_w, attn_out, o_buf, hidden, q_dim)
    mut r = vec_add(x, o_buf, hidden)
    mut r = 0
}

// Post-attention norm + MLP
fn fl_post_mlp(x: i64, c: i64, base_ptr: i64, normed: i64) (r: i64) {
    let meta: i64 = 0
    mut meta = __mem_load(c)
    let hidden: i64 = 0
    mut hidden = __mem_load(c + 8)
    let inter: i64 = 0
    mut inter = __mem_load(c + 64)
    let ln2_w: i64 = 0
    mut ln2_w = get_tensor(meta, __mem_load(base_ptr) + 5)
    mut r = rmsnorm(x, ln2_w, normed, hidden)
    mut r = mlp_compute(x, meta, __mem_load(base_ptr), normed, hidden, inter)
    mut r = 0
}

// Forward layer - orchestrates sub-functions
fn forward_layer(x: i64, c: i64, layer_idx: i64, pos: i64, kv_k: i64, kv_v: i64) (r: i64) {    let base_ptr: i64 = 0
    mut base_ptr = __malloc(8)
    mut r = __mem_store(base_ptr, 3 + layer_idx * 9)

    let normed: i64 = 0    mut normed = fl_rmsnorm(x, c, base_ptr)

    let q_dim: i64 = 0
    mut q_dim = __mem_load(c + 48)
    let kv_dim: i64 = 0
    mut kv_dim = __mem_load(c + 56)
    let q_buf: i64 = 0
    mut q_buf = __malloc(q_dim * 4)
    let k_buf: i64 = 0
    mut k_buf = __malloc(kv_dim * 4)
    let v_buf: i64 = 0
    mut v_buf = __malloc(kv_dim * 4)    mut r = fl_qkv(normed, c, base_ptr, q_buf, k_buf, v_buf)

    let attn_out: i64 = 0    mut attn_out = attn_phase(q_buf, k_buf, v_buf, kv_k, kv_v, pos, c)    mut r = fl_output(x, attn_out, c, base_ptr)    mut r = fl_post_mlp(x, c, base_ptr, normed)
    mut r = 0
}

// Embedding lookup
fn forward_embed(c: i64, token: i64) (r: i64) {
    let meta: i64 = 0
    mut meta = __mem_load(c)
    let hidden: i64 = 0
    mut hidden = __mem_load(c + 8)
    let embed_w: i64 = 0
    mut embed_w = get_tensor(meta, 0)
    let x: i64 = 0
    mut x = __malloc(hidden * 4)
    mut r = embedding_lookup(embed_w, token, x, hidden)
    mut r = x
}

// Layer loop
fn forward_layers(x: i64, c: i64, pos: i64, kv_k_arr: i64, kv_v_arr: i64) (r: i64) {
    let n_layers: i64 = 0
    mut n_layers = __mem_load(c + 16)
    let layer: i64 = 0
    mut layer = 0
    while layer < n_layers {
        let kv_dim: i64 = 0
        mut kv_dim = __mem_load(c + 56)
        let kv_off: i64 = 0
        mut kv_off = layer * 1024 * kv_dim * 4
        mut r = forward_layer(x, c, layer, pos, kv_k_arr + kv_off, kv_v_arr + kv_off)
        mut layer = layer + 1
    }
    mut r = 0
}

// Final norm + LM head + argmax
fn forward_logits(c: i64, x: i64) (r: i64) {
    let meta: i64 = 0
    mut meta = __mem_load(c)
    let hidden: i64 = 0
    mut hidden = __mem_load(c + 8)
    let norm_w: i64 = 0
    mut norm_w = get_tensor(meta, 1)
    let normed: i64 = 0
    mut normed = __malloc(hidden * 4)
    mut r = rmsnorm(x, norm_w, normed, hidden)
    let vocab: i64 = 0
    mut vocab = __mem_load(c + 72)
    let lm_w: i64 = 0
    mut lm_w = get_tensor(meta, 2)
    let logits: i64 = 0
    mut logits = __malloc(vocab * 4)
    mut r = matvec(lm_w, normed, logits, vocab, hidden)
    mut r = logit_softcap(logits, vocab, 30.0)
    if cfg_get(c, 10) == 1 {
        mut r = cfg_set(c, 11, logits_checksum(logits, vocab))
    }
    mut r = argmax(logits, vocab)
}

// A checksum of the 4-byte patterns of n floats, for the trace.
fn logits_checksum(arr: i64, n: i64) (r: i64) {
    let ck: i64 = 0
    let i: i64 = 0
    let bits: i64 = 0
    mut i = 0
    while i < n {
        mut bits = __byte_load(arr, i * 4) + __byte_load(arr, i * 4 + 1) * 256 + __byte_load(arr, i * 4 + 2) * 65536 + __byte_load(arr, i * 4 + 3) * 16777216
        mut ck = (ck * 31 + bits) % 1000000007
        mut i = i + 1
    }
    mut r = ck
}

// Full forward pass
fn forward(c: i64, token: i64, pos: i64, kv_k_arr: i64, kv_v_arr: i64) (r: i64) {
    let x: i64 = 0
    mut x = forward_embed(c, token)
    mut r = forward_layers(x, c, pos, kv_k_arr, kv_v_arr)
    let out: i64 = 0
    mut out = forward_logits(c, x)
    if cfg_get(c, 10) == 1 {
        mut r = print_str("pos ")
        mut r = print_num(pos)
        mut r = print_str(" in ")
        mut r = print_num(token)
        mut r = print_str(" out ")
        mut r = print_num(out)
        mut r = print_str(" logits ")
        mut r = print_int(cfg_get(c, 11))
    }
    mut r = out
}

// === Main ===
fn main(argc: i32, argv: i64) (r: i32) {
    mut r = print_line("Gemma-4-E4B Inference Engine (alang)")

    if argc < 2 {
        mut r = print_line("Usage: gemma_inf <weights.bin> [prompt] [trace]")
        mut r = print_line("Mock: python3 gemma_mock_weights.py --output /tmp/gemma_mock.bin")
        mut r = 1
    } else {
        let model_path: i64 = 0
        mut model_path = __mem_load(argv + 8)

        mut r = print_line("Loading model...")
        let meta: i64 = 0
        mut meta = load_model(model_path)

        if meta < 0 {
            mut r = print_line("Failed to load model.")
            mut r = 1
        } else {
            let header: i64 = 0
            mut header = __mem_load(meta)
            let hidden: i64 = 0
            mut hidden = __mem_load(header + 16)
            let c: i64 = 0
            mut c = __malloc(96)
            let n_layers: i64 = 0
            mut n_layers = __mem_load(header + 24)
            let n_heads: i64 = 0
            mut n_heads = __mem_load(header + 32)
            let n_kv_heads: i64 = 0
            mut n_kv_heads = __mem_load(header + 40)
            let head_dim: i64 = 0
            mut head_dim = __mem_load(header + 48)
            let vocab: i64 = 0
            mut vocab = __mem_load(header + 56)
            let inter: i64 = 0
            mut inter = __mem_load(header + 64)
            let q_dim: i64 = 0
            mut q_dim = n_heads * head_dim
            let kv_dim: i64 = 0
            mut kv_dim = n_kv_heads * head_dim
            mut r = cfg_set(c, 0, meta)
            mut r = cfg_set(c, 1, hidden)
            mut r = cfg_set(c, 2, n_layers)
            mut r = cfg_set(c, 3, n_heads)
            mut r = cfg_set(c, 4, n_kv_heads)
            mut r = cfg_set(c, 5, head_dim)
            mut r = cfg_set(c, 6, q_dim)
            mut r = cfg_set(c, 7, kv_dim)
            mut r = cfg_set(c, 8, inter)
            mut r = cfg_set(c, 9, vocab)
            let trace: i64 = 0
            if argc > 3 {
                mut trace = 1
            }
            mut r = cfg_set(c, 10, trace)
            mut r = cfg_set(c, 11, 0)

            mut r = print_line("Model loaded!")
            mut r = print_str("  Hidden: ")
            mut r = print_int(hidden)
            mut r = print_line("")
            mut r = print_str("  Layers: ")
            mut r = print_int(n_layers)
            mut r = print_line("")
            mut r = print_str("  Vocab: ")
            mut r = print_int(vocab)
            mut r = print_line("")

            let max_seq: i64 = 0
            mut max_seq = 1024
            let kv_size: i64 = 0
            mut kv_size = n_layers * max_seq * kv_dim * 4
            let kv_k_arr: i64 = 0
            mut kv_k_arr = __malloc(kv_size)
            let kv_v_arr: i64 = 0
            mut kv_v_arr = __malloc(kv_size)

            let bos: i64 = 0
            mut bos = 2
            let eos: i64 = 0
            mut eos = 1

            let tokens: i64 = 0
            mut tokens = __malloc(256 * 8)
            let n_tokens: i64 = 0
            mut n_tokens = 0
            mut r = __mem_store(tokens, bos)
            mut n_tokens = 1

            if argc > 2 {
                let prompt: i64 = 0
                mut prompt = __mem_load(argv + 16)
                let pi: i64 = 0
                mut pi = 0
                let done: i64 = 0
                mut done = 0
                while done == 0 {
                    let ch: i64 = 0
                    mut ch = __byte_load(prompt, pi)
                    if ch == 0 {
                        mut done = 1
                    } else {
                        if n_tokens < 255 {
                            mut r = __mem_store(tokens + n_tokens * 8, ch)
                            mut n_tokens = n_tokens + 1
                        }
                        mut pi = pi + 1
                    }
                }
            }

            mut r = print_str("Tokens: ")
            mut r = print_int(n_tokens)
            mut r = print_line("")

            mut r = print_line("Output:")

            // Process input tokens
            let ti: i64 = 0
            mut ti = 0
            let pos: i64 = 0
            mut pos = 0
            let cur_token: i64 = 0
            mut cur_token = bos
            while ti < n_tokens {
                mut cur_token = __mem_load(tokens + ti * 8)
                let next_tok: i64 = 0
                mut next_tok = forward(c, cur_token, pos, kv_k_arr, kv_v_arr)
                mut pos = pos + 1
                mut ti = ti + 1
            }

            // Generate tokens
            let max_gen: i64 = 0
            mut max_gen = 50
            let gen: i64 = 0
            mut gen = 0
            mut cur_token = forward(c, __mem_load(tokens + (n_tokens - 1) * 8), pos, kv_k_arr, kv_v_arr)
            mut pos = pos + 1
            while gen < max_gen {
                if cur_token == eos {
                    mut gen = max_gen
                } else {
                    if cur_token < 256 {
                        if cur_token >= 32 {
                            if trace == 0 {
                                mut r = print_char(cur_token)
                            }
                        }
                    } else {
                        mut r = print_str("[T")
                        mut r = print_int(cur_token)
                        mut r = print_str("]")
                    }
                    let nt: i64 = 0
                    mut nt = forward(c, cur_token, pos, kv_k_arr, kv_v_arr)
                    mut cur_token = nt
                    mut pos = pos + 1
                    mut gen = gen + 1
                }
            }
            mut r = print_line("")
            mut r = print_line("Done.")
            mut r = 0
        }
    }
}
