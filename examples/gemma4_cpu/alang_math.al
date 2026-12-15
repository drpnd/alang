// OS-selectable syscall numbers (defined here for global visibility)
let g_sys_write: i64 = 4
let g_sys_read: i64 = 3
let g_sys_open: i64 = 5
let g_sys_lseek: i64 = 199

// ============================================================
// alang_math.al — Pure alang math primitives for LLM inference
// NO C/C++ dependencies, NO libm. Everything implemented in alang.
// ============================================================

// --- f32 memory helpers ---
let g_scratch8: i64 = 0
let g_io_buf: i64 = 0  // Pre-allocated 64MB I/O buffer

fn f32_load(ptr: i64) (r: f32) {
    mut r = __mem_load_f32(ptr)
}
fn f32_store(ptr: i64, val: f32) {
    __mem_store_f32(ptr, val)
}

// --- Math functions (using libc) ---
fn alang_sqrt(x: f32) (r: f32) {
    mut r = __sqrtf(x)
}

fn alang_log(x: f32) (r: f32) {
    mut r = __logf(x)
}

fn alang_exp(x: f32) (r: f32) {
    mut r = __expf(x)
}

fn alang_tanh(x: f32) (r: f32) {
    mut r = __tanhf(x)
}

fn alang_sin(x: f32) (r: f32) {
    mut r = __sinf(x)
}

fn alang_cos(x: f32) (r: f32) {
    mut r = __cosf(x)
}

fn alang_pow(base: f32, exp: f32) (r: f32) {
    mut r = __powf(base, exp)
}

// --- Core matrix operations ---

// matmul: C[m,n] = A[m,k] @ B[k,n]
fn matmul(a_ptr: i64, b_ptr: i64, c_ptr: i64, m: i64, k: i64, n: i64) {
    let i: i64 = 0
    while i < m {
        let j: i64 = 0
        while j < n {
            let sum_off: i64 = (i * n + j) * 4
            __mem_store_f32(c_ptr + sum_off, 0.0)
            let l: i64 = 0
            while l < k {
                let a_val: f32 = __mem_load_f32(a_ptr + (i * k + l) * 4)
                let b_val: f32 = __mem_load_f32(b_ptr + (l * n + j) * 4)
                let prev: f32 = __mem_load_f32(c_ptr + sum_off)
                __mem_store_f32(c_ptr + sum_off, prev + a_val * b_val)
                mut l = l + 1
            }
            mut j = j + 1
        }
        mut i = i + 1
    }
}

// matmul_transpose_b: C[m,n] = A[m,k] @ B^T[n,k]
fn matmul_transpose_b(a_ptr: i64, b_ptr: i64, c_ptr: i64, m: i64, k: i64, n: i64) {
    let kk: i64 = k
    let nn: i64 = n
    let aa: i64 = a_ptr
    let bb: i64 = b_ptr
    let cc: i64 = c_ptr
    let i: i64 = 0
    while i < m {
        let j: i64 = 0
        while j < nn {
            let sum_off: i64 = (i * nn + j) * 4
            __mem_store_f32(cc + sum_off, 0.0)
            let l: i64 = 0
            while l < kk {
                let a_off: i64 = (i * kk + l) * 4
                let b_off: i64 = (j * kk + l) * 4
                let a_val: f32 = __mem_load_f32(aa + a_off)
                let b_val: f32 = __mem_load_f32(bb + b_off)
                let prev: f32 = __mem_load_f32(cc + sum_off)
                __mem_store_f32(cc + sum_off, prev + a_val * b_val)
                mut l = l + 1
            }
            mut j = j + 1
        }
        mut i = i + 1
    }
}

// RMSNorm: y = x * rsqrt(mean(x^2) + eps) * weight
fn rmsnorm(x_ptr: i64, w_ptr: i64, out_ptr: i64, n: i64, eps: f32) {
    let ms: f32 = 0.0
    let i: i64 = 0
    while i < n {
        let v1: f32 = __mem_load_f32(x_ptr + i * 4)
        mut ms = ms + v1 * v1
        mut i = i + 1
    }
    let ms_final: f32 = ms
    let ms_avg: f32 = ms_final / n
    let scale: f32 = 1.0 / alang_sqrt(ms_avg + eps)
    mut i = 0
    while i < n {
        let v2: f32 = __mem_load_f32(x_ptr + i * 4)
        let w: f32 = __mem_load_f32(w_ptr + i * 4)
        __mem_store_f32(out_ptr + i * 4, v2 * scale * w)
        mut i = i + 1
    }
}

// RMSNorm without (1+weight) - for q_norm and k_norm
// HuggingFace Gemma4: q_norm/k_norm use weight directly, not (1+weight)
fn rmsnorm_noscale(x_ptr: i64, w_ptr: i64, out_ptr: i64, n: i64, eps: f32) {
    let ms: f32 = 0.0
    let i: i64 = 0
    while i < n {
        let v1: f32 = __mem_load_f32(x_ptr + i * 4)
        mut ms = ms + v1 * v1
        mut i = i + 1
    }
    let ms_avg: f32 = ms / n
    let scale: f32 = 1.0 / alang_sqrt(ms_avg + eps)
    mut i = 0
    while i < n {
        let v2: f32 = __mem_load_f32(x_ptr + i * 4)
        let w: f32 = __mem_load_f32(w_ptr + i * 4)
        __mem_store_f32(out_ptr + i * 4, v2 * scale * w)
        mut i = i + 1
    }
}

// Softmax in-place
fn softmax(x_ptr: i64, n: i64) {
    let maxval: f32 = __mem_load_f32(x_ptr)
    let i: i64 = 1
    while i < n {
        let v1: f32 = __mem_load_f32(x_ptr + i * 4)
        if v1 > maxval {
            mut maxval = v1
        }
        mut i = i + 1
    }
    let sum: f32 = 0.0
    mut i = 0
    while i < n {
        let v2: f32 = __mem_load_f32(x_ptr + i * 4)
        let ev: f32 = alang_exp(v2 - maxval)
        __mem_store_f32(x_ptr + i * 4, ev)
        mut sum = sum + ev
        mut i = i + 1
    }
    mut i = 0
    while i < n {
        let v3: f32 = __mem_load_f32(x_ptr + i * 4)
        __mem_store_f32(x_ptr + i * 4, v3 / sum)
        mut i = i + 1
    }
}

// GELU (tanh approximation)
fn gelu(x_ptr: i64, out_ptr: i64, n: i64) {
    let i: i64 = 0
    while i < n {
        let v: f32 = __mem_load_f32(x_ptr + i * 4)
        let v3: f32 = v * v * v
        let inner: f32 = 0.7978845808 * (v + 0.044715 * v3)
        let t: f32 = alang_tanh(inner)
        let result: f32 = 0.5 * v * (1.0 + t)
        __mem_store_f32(out_ptr + i * 4, result)
        mut i = i + 1
    }
}

// Argmax
fn argmax(x_ptr: i64, n: i64) (r: i64) {
    let best: i64 = 0
    let bestval: f32 = __mem_load_f32(x_ptr)
    let i: i64 = 1
    while i < n {
        let val: f32 = __mem_load_f32(x_ptr + i * 4)
        if val > bestval {
            mut bestval = val
            mut best = i
        }
        mut i = i + 1
    }
    mut r = best
}

// Apply RoPE (split-half)
let g_rope_cos: i64 = 0
let g_rope_sin: i64 = 0

fn compute_rope_table(half: i64, pos: i64, theta: f32, full_half: i64) {
    let i: i64 = 0
    while i < half {
        let i_f: f32 = i
        let full_half_f: f32 = full_half
        let freq: f32 = 1.0 / alang_pow(theta, i_f / full_half_f)
        let angle: f32 = pos * freq
        __mem_store_f32(g_rope_cos + i * 4, alang_cos(angle))
        __mem_store_f32(g_rope_sin + i * 4, alang_sin(angle))
        mut i = i + 1
    }
}

fn apply_rope_head(qh_base: i64, half: i64, full_half: i64, pos: i64, theta: f32) {
    compute_rope_table(half, pos, theta, full_half)
    let i: i64 = 0
    while i < half {
        let c: f32 = __mem_load_f32(g_rope_cos + i * 4)
        let s: f32 = __mem_load_f32(g_rope_sin + i * 4)
        let off1: i64 = qh_base + i * 4
        let off2: i64 = qh_base + (full_half + i) * 4
        let q1: f32 = __mem_load_f32(off1)
        let q2: f32 = __mem_load_f32(off2)
        __mem_store_f32(off1, q1 * c - q2 * s)
        __mem_store_f32(off2, q1 * s + q2 * c)
        mut i = i + 1
    }
}

fn apply_rope(q_ptr: i64, nh: i64, hd: i64, pos: i64, theta: f32, partial_rotary: f32) {
    let rot_dim: i64 = hd * partial_rotary
    if rot_dim % 2 != 0 {
        let rd: i64 = rot_dim - 1
        mut rot_dim = rd
    }
    let half_dim: i64 = rot_dim / 2
    let full_half: i64 = hd / 2
    if half_dim == 0 { return }
    let h: i64 = 0
    while h < nh {
        let qh_base: i64 = q_ptr + h * hd * 4
        apply_rope_head(qh_base, half_dim, full_half, pos, theta)
        mut h = h + 1
    }
}

// bf16 array to f32 array
fn bf16_to_f32_array(src_ptr: i64, dst_ptr: i64, n: i64) {
    let i: i64 = 0
    while i < n {
                                let val: f32 = __mem_load_bf16(src_ptr + i * 2)
        __mem_store_f32(dst_ptr + i * 4, val)
        mut i = i + 1
    }
}
