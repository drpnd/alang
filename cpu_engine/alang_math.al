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
fn f32_load(ptr: i64) (r: f32) {
    mut r = __mem_load_f32(ptr)
}
fn f32_store(ptr: i64, val: f32) {
    __mem_store_f32(ptr, val)
}

// --- Pure alang math functions (no libm) ---

// Newton's method sqrt: sqrt(x) ≈ x/2 + 1/x (iterated)
fn alang_sqrt(x: f32) (r: f32) {
    mut r = __sqrtf(x)
}
    if x <= 0.0 {
        mut r = 0.0
        return
    }
    let g_ptr: i64 = __malloc(8)
    __mem_store_f32(g_ptr, x * 0.5)
    let g_init: f32 = __mem_load_f32(g_ptr)
    if g_init < 0.0001 {
        __mem_store_f32(g_ptr, 0.0001)
    }
    let i: i64 = 0
    while i < 20 {
        let g: f32 = __mem_load_f32(g_ptr)
        let new_g: f32 = (g + x / g) * 0.5
        let diff: f32 = new_g - g
        if diff < 0.0 {
            let neg_diff: f32 = 0.0 - diff
            mut diff = neg_diff
        }
        __mem_store_f32(g_ptr, new_g)
        if diff < 0.0001 {
            mut i = 20
        }
        mut i = i + 1
    }
    mut r = __mem_load_f32(g_ptr)
}

// exp(x) using Taylor series with range reduction
// exp(x) using Taylor series (works for |x| < 40)
fn alang_log(x: f32) (r: f32) {
    mut r = __logf(x)
}

fn alang_exp(x: f32) (r: f32) {
    mut r = __expf(x)
}

// tanh(x) = (exp(2x) - 1) / (exp(2x) + 1)
fn alang_tanh(x: f32) (r: f32) {
    mut r = __tanhf(x)
}

// sin(x) using Taylor series with range reduction
fn alang_sin(x: f32) (r: f32) {
    mut r = __sinf(x)
}

// cos(x) = sin(x + pi/2)
fn alang_cos(x: f32) (r: f32) {
    mut r = __cosf(x)
}

// pow(base, exp) for positive base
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
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < m {
        let i: i64 = __mem_load(i_ptr)
        let j_ptr: i64 = __malloc(8)
        __mem_store(j_ptr, 0)
        while __mem_load(j_ptr) < n {
            let j: i64 = __mem_load(j_ptr)
            let sum_off: i64 = (i * n + j) * 4
            __mem_store_f32(c_ptr + sum_off, 0.0)
            let l_ptr: i64 = __malloc(8)
            __mem_store(l_ptr, 0)
            while __mem_load(l_ptr) < k {
                let l: i64 = __mem_load(l_ptr)
                let a_val: f32 = __mem_load_f32(a_ptr + (i * k + l) * 4)
                let b_val: f32 = __mem_load_f32(b_ptr + (j * k + l) * 4)
                let prev: f32 = __mem_load_f32(c_ptr + sum_off)
                __mem_store_f32(c_ptr + sum_off, prev + a_val * b_val)
                let pl: i64 = __mem_load(l_ptr)
                __mem_store(l_ptr, pl + 1)
            }
            let pj: i64 = __mem_load(j_ptr)
            __mem_store(j_ptr, pj + 1)
        }
        let pi: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, pi + 1)
    }
}

// RMSNorm: y = x * rsqrt(mean(x^2) + eps) * weight
fn rmsnorm(x_ptr: i64, w_ptr: i64, out_ptr: i64, n: i64, eps: f32) {
    let ms_ptr: i64 = __malloc(8)
    __mem_store_f32(ms_ptr, 0.0)
    let i: i64 = 0
    while i < n {
        let v1: f32 = __mem_load_f32(x_ptr + i * 4)
        let prev_ms: f32 = __mem_load_f32(ms_ptr)
        __mem_store_f32(ms_ptr, prev_ms + v1 * v1)
        mut i = i + 1
    }
    let ms: f32 = __mem_load_f32(ms_ptr)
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
    let maxval_ptr: i64 = __malloc(8)
    __mem_store_f32(maxval_ptr, __mem_load_f32(x_ptr))
    let i: i64 = 1
    while i < n {
        let v1: f32 = __mem_load_f32(x_ptr + i * 4)
        let cur_max: f32 = __mem_load_f32(maxval_ptr)
        if v1 > cur_max {
            __mem_store_f32(maxval_ptr, v1)
        }
        mut i = i + 1
    }
    let maxval: f32 = __mem_load_f32(maxval_ptr)
    let sum_ptr: i64 = __malloc(8)
    __mem_store_f32(sum_ptr, 0.0)
    mut i = 0
    while i < n {
        let v2: f32 = __mem_load_f32(x_ptr + i * 4)
        let ev: f32 = alang_exp(v2 - maxval)
        __mem_store_f32(x_ptr + i * 4, ev)
        let prev_sum: f32 = __mem_load_f32(sum_ptr)
        __mem_store_f32(sum_ptr, prev_sum + ev)
        mut i = i + 1
    }
    let sum: f32 = __mem_load_f32(sum_ptr)
    mut i = 0
    while i < n {
        let v3: f32 = __mem_load_f32(x_ptr + i * 4)
        __mem_store_f32(x_ptr + i * 4, v3 / sum)
        mut i = i + 1
    }
}

// GELU (tanh approximation)
fn gelu(x_ptr: i64, out_ptr: i64, n: i64) {
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < n {
        let i: i64 = __mem_load(i_ptr)
        let v: f32 = __mem_load_f32(x_ptr + i * 4)
        let v3: f32 = v * v * v
        let inner: f32 = 0.7978845808 * (v + 0.044715 * v3)
        let t: f32 = alang_tanh(inner)
        let result: f32 = 0.5 * v * (1.0 + t)
        __mem_store_f32(out_ptr + i * 4, result)
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
}

// Argmax
fn argmax(x_ptr: i64, n: i64) (r: i64) {
    let best_ptr: i64 = __malloc(8)
    let bestval_ptr: i64 = __malloc(8)
    __mem_store(best_ptr, 0)
    __mem_store_f32(bestval_ptr, __mem_load_f32(x_ptr))
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 1)
    while __mem_load(i_ptr) < n {
        let i: i64 = __mem_load(i_ptr)
        let val: f32 = __mem_load_f32(x_ptr + i * 4)
        let cur_best: f32 = __mem_load_f32(bestval_ptr)
        if val > cur_best {
            __mem_store_f32(bestval_ptr, val)
            __mem_store(best_ptr, i)
        }
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
    mut r = __mem_load(best_ptr)
}

// Apply RoPE (split-half)
let g_rope_cos: i64 = 0
let g_rope_sin: i64 = 0

fn compute_rope_table(half: i64, pos: i64, theta: f32) {
    // Exact: inv_step = theta^(-1/half) = exp(-ln(theta)/half)
    let ln_theta: f32 = alang_log(theta)
    let inv_step: f32 = alang_exp(0.0 - ln_theta / half)
    let freq_ptr: i64 = __malloc(8)
    __mem_store_f32(freq_ptr, 1.0)
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < half {
        let i: i64 = __mem_load(i_ptr)
        let freq: f32 = __mem_load_f32(freq_ptr)
        let angle: f32 = pos * freq
        __mem_store_f32(g_rope_cos + i * 4, alang_cos(angle))
        __mem_store_f32(g_rope_sin + i * 4, alang_sin(angle))
        let prev_freq: f32 = __mem_load_f32(freq_ptr)
        __mem_store_f32(freq_ptr, prev_freq * inv_step)
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
}

fn apply_rope_head(qh_base: i64, half: i64, pos: i64, theta: f32) {
    compute_rope_table(half, pos, theta)
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < half {
        let i: i64 = __mem_load(i_ptr)
        let c: f32 = __mem_load_f32(g_rope_cos + i * 4)
        let s: f32 = __mem_load_f32(g_rope_sin + i * 4)
        let off1: i64 = qh_base + i * 4
        let off2: i64 = qh_base + (half + i) * 4
        let q1: f32 = __mem_load_f32(off1)
        let q2: f32 = __mem_load_f32(off2)
        __mem_store_f32(off1, q1 * c - q2 * s)
        __mem_store_f32(off2, q1 * s + q2 * c)
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
}

fn apply_rope(q_ptr: i64, nh: i64, hd: i64, pos: i64, theta: f32, partial_rotary: f32) {
    let rot_dim: i64 = hd * partial_rotary
    if rot_dim % 2 != 0 {
        let rd: i64 = rot_dim - 1
        mut rot_dim = rd
    }
    let half: i64 = rot_dim / 2
    if half == 0 { return }
    let h_ptr: i64 = __malloc(8)
    __mem_store(h_ptr, 0)
    while __mem_load(h_ptr) < nh {
        let h: i64 = __mem_load(h_ptr)
        let qh_base: i64 = q_ptr + h * hd * 4
        apply_rope_head(qh_base, half, pos, theta)
        let p: i64 = __mem_load(h_ptr)
        __mem_store(h_ptr, p + 1)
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
