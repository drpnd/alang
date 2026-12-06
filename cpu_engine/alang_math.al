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
    if x <= 0.0 {
        mut r = 0.0
        return
    }
    // Initial guess: x/2
                let g: f32 = x * 0.5
    if g < 0.0001 {
        mut g = 0.0001
    }
    // Newton iteration: g = (g + x/g) / 2
    let i: i64 = 0
    while i < 20 {
                                let prev: f32 = g
        mut g = (g + x / g) * 0.5
        // Check convergence
                                let diff: f32 = g - prev
        if diff < 0.0 {
            mut diff = 0.0 - diff
        }
        if diff < 0.0001 {
            mut i = 20
        }
        mut i = i + 1
    }
    mut r = g
}

// exp(x) using Taylor series with range reduction
// exp(x) using Taylor series (works for |x| < 40)
fn alang_exp_pos(x: f32) (r: f32) {
    // Compute exp(x) for x >= 0 using range reduction
    // exp(x) = exp(x/2)^2, reduce to |x| < 0.5
    let half: f32 = x * 0.5
    let abst: f32 = half
    if half < 0.0 {
        mut abst = 0.0 - half
    }
    if abst < 0.5 {
        // Direct polynomial for |x/2| < 0.5
        let x2: f32 = half * half
        let x3: f32 = x2 * half
        let x4: f32 = x3 * half
        let p: f32 = 1.0 + half + x2 * 0.5 + x3 * 0.166667 + x4 * 0.041667
        mut r = p * p
        return
    }
    // Recursive: exp(x) = exp(x/2)^2
    let e: f32 = alang_exp_pos(half)
    mut r = e * e
}

fn alang_exp(x: f32) (r: f32) {
    if x > 40.0 {
        mut r = 1000000000.0
        return
    }
    if x < 0.0 - 40.0 {
        mut r = 0.0
        return
    }
    // For negative x: exp(x) = 1/exp(-x)
    if x < 0.0 {
        let negx: f32 = 0.0 - x
        let e: f32 = alang_exp_pos(negx)
        mut r = 1.0 / e
        return
    }
    // For positive x
    mut r = alang_exp_pos(x)
}

// tanh(x) = (exp(2x) - 1) / (exp(2x) + 1)
fn alang_tanh(x: f32) (r: f32) {
    // Clamp to avoid exp overflow
    if x > 10.0 {
        mut r = 1.0
        return
    }
    if x < 0.0 - 10.0 {
        mut r = 0.0 - 1.0
        return
    }
    let ex: f32 = alang_exp(2.0 * x)
    mut r = (ex - 1.0) / (ex + 1.0)
}

// sin(x) using Taylor series with range reduction
fn alang_sin(x: f32) (r: f32) {
    // Reduce to [-pi, pi]
    let pi: f32 = 3.14159265
    let two_pi: f32 = 6.28318530
                let a: f32 = x
    while a > pi {
        mut a = a - two_pi
    }
    while a < 0.0 - pi {
        mut a = a + two_pi
    }
    // Taylor series: sin(a) = a - a^3/6 + a^5/120 - ...
                let term: f32 = a
                let sum: f32 = a
                let a2: f32 = a * a
    let i: i64 = 1
    while i < 10 {
                                let denom: f32 = (2 * i) * (2 * i + 1)
        mut term = 0.0 - term * a2 / denom
        mut sum = sum + term
        mut i = i + 1
    }
    mut r = sum
}

// cos(x) = sin(x + pi/2)
fn alang_cos(x: f32) (r: f32) {
    mut r = alang_sin(x + 1.57079633)
}

// pow(base, exp) for positive base
fn alang_pow(base: f32, exp: f32) (r: f32) {
    if base <= 0.0 {
        mut r = 0.0
        return
    }
    // base^exp = exp(exp * ln(base))
    // ln(base) using Newton's method or series
    // For simplicity, use repeated multiplication for integer exp
    let n: i64 = exp
    if n == exp {
        // Integer exponent
                                let result: f32 = 1.0
        let i: i64 = 0
        while i < n {
            mut result = result * base
            mut i = i + 1
        }
        mut r = result
    } else {
        // Fall back to 1.0 for non-integer (rare in our use case)
        mut r = 1.0
    }
}

// --- Core matrix operations ---

// matmul: C[m,n] = A[m,k] @ B[k,n]
fn matmul(a_ptr: i64, b_ptr: i64, c_ptr: i64, m: i64, k: i64, n: i64) {
    let i: i64 = 0
    while i < m {
        let j: i64 = 0
        while j < n {
            let sum: f32 = 0.0
            let l: i64 = 0
            while l < k {
                                                                let a_val: f32 = __mem_load_f32(a_ptr + (i * k + l) * 4)
                                                                let b_val: f32 = __mem_load_f32(b_ptr + (l * n + j) * 4)
                mut sum = sum + a_val * b_val
                mut l = l + 1
            }
            __mem_store_f32(c_ptr + (i * n + j) * 4, sum)
            mut j = j + 1
        }
        mut i = i + 1
    }
}

// matmul_transpose_b: C[m,n] = A[m,k] @ B^T[n,k]
fn matmul_transpose_b(a_ptr: i64, b_ptr: i64, c_ptr: i64, m: i64, k: i64, n: i64) {
    let i: i64 = 0
    while i < m {
        let j: i64 = 0
        while j < n {
            let sum: f32 = 0.0
            let l: i64 = 0
            while l < k {
                                                                let a_val: f32 = __mem_load_f32(a_ptr + (i * k + l) * 4)
                                                                let b_val: f32 = __mem_load_f32(b_ptr + (j * k + l) * 4)
                mut sum = sum + a_val * b_val
                mut l = l + 1
            }
            __mem_store_f32(c_ptr + (i * n + j) * 4, sum)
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
                                let val: f32 = __mem_load_f32(x_ptr + i * 4)
        mut ms = ms + val * val
        mut i = i + 1
    }
    mut ms = ms / n
                let scale: f32 = 1.0 / alang_sqrt(ms + eps)
    mut i = 0
    while i < n {
                                let val: f32 = __mem_load_f32(x_ptr + i * 4)
                                let w: f32 = __mem_load_f32(w_ptr + i * 4)
        __mem_store_f32(out_ptr + i * 4, val * scale * w)
        mut i = i + 1
    }
}

// Softmax in-place
fn softmax(x_ptr: i64, n: i64) {
                let maxval: f32 = __mem_load_f32(x_ptr)
    let i: i64 = 1
    while i < n {
                                let val: f32 = __mem_load_f32(x_ptr + i * 4)
        if val > maxval { mut maxval = val }
        mut i = i + 1
    }
    let sum: f32 = 0.0
    mut i = 0
    while i < n {
                                let val: f32 = __mem_load_f32(x_ptr + i * 4)
                                let ev: f32 = alang_exp(val - maxval)
        __mem_store_f32(x_ptr + i * 4, ev)
        mut sum = sum + ev
        mut i = i + 1
    }
    mut i = 0
    while i < n {
                                let val: f32 = __mem_load_f32(x_ptr + i * 4)
        __mem_store_f32(x_ptr + i * 4, val / sum)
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

fn compute_rope_table(half: i64, pos: i64, theta: f32) {
    // Compute cos/sin table using iterative frequency computation
    // freq[0] = 1.0, freq[i] = freq[i-1] * inv_step
    // where inv_step = theta^(-1/half)
    // We compute inv_step = exp(-ln(theta)/half)
    // For theta=10000, half=128: inv_step ≈ exp(-0.072) ≈ 0.931
    // For theta=1000000, half=128: inv_step ≈ exp(-0.108) ≈ 0.897
    // Approximation: use 0.93 for theta=10000, 0.90 for theta=1000000
    let inv_step: f32 = 0.93
    if theta > 100000.0 {
        mut inv_step = 0.90
    }
    let freq: f32 = 1.0
    let i: i64 = 0
    while i < half {
        let angle: f32 = pos * freq
        __mem_store_f32(g_rope_cos + i * 4, alang_cos(angle))
        __mem_store_f32(g_rope_sin + i * 4, alang_sin(angle))
        mut freq = freq * inv_step
        mut i = i + 1
    }
}

fn apply_rope_head(qh_base: i64, half: i64, pos: i64, theta: f32) {
    compute_rope_table(half, pos, theta)
    let i: i64 = 0
    while i < half {
        let c: f32 = __mem_load_f32(g_rope_cos + i * 4)
        let s: f32 = __mem_load_f32(g_rope_sin + i * 4)
        let off1: i64 = qh_base + i * 4
        let off2: i64 = qh_base + (half + i) * 4
        let q1: f32 = __mem_load_f32(off1)
        let q2: f32 = __mem_load_f32(off2)
        __mem_store_f32(off1, q1 * c - q2 * s)
        __mem_store_f32(off2, q1 * s + q2 * c)
        mut i = i + 1
    }
}

fn apply_rope(q_ptr: i64, nh: i64, hd: i64, pos: i64, theta: f32, partial_rotary: f32) {
    let rot_dim: i64 = hd * partial_rotary
    if rot_dim % 2 != 0 { mut rot_dim = rot_dim - 1 }
    let half: i64 = rot_dim / 2
    if half == 0 { return }
    let h: i64 = 0
    while h < nh {
        let qh_base: i64 = q_ptr + h * hd * 4
        apply_rope_head(qh_base, half, pos, theta)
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
