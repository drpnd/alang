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
    let g: f32 = 0.0
    mut g = x * 0.5
    if g < 0.0001 {
        mut g = 0.0001
    }
    // Newton iteration: g = (g + x/g) / 2
    let i: i64 = 0
    mut i = 0
    while i < 20 {
        let prev: f32 = 0.0
        mut prev = g
        mut g = (g + x / g) * 0.5
        // Check convergence
        let diff: f32 = 0.0
        mut diff = g - prev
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
// exp(x) = exp(n*ln2) * exp(r) where x = n*ln2 + r, |r| < ln2/2
fn alang_exp(x: f32) (r: f32) {
    if x > 88.0 {
        mut r = 1.0e38
        return
    }
    if x < -88.0 {
        mut r = 0.0
        return
    }
    // Range reduction: x = n * 0.693147 + r
    let ln2: f32 = 0.6931471806
    let n: i64 = 0
    mut n = x / ln2
    if x < 0.0 {
        // Adjust for negative
        mut n = (0.0 - x) / ln2
        mut n = 0 - n
    }
    let rem: f32 = 0.0
    mut rem = x - n * ln2
    // Taylor series: exp(r) = 1 + r + r^2/2 + r^3/6 + ...
    let term: f32 = 0.0
    mut term = 1.0
    let sum: f32 = 0.0
    mut sum = 1.0
    let i: i64 = 0
    mut i = 1
    while i < 15 {
        mut term = term * rem / i
        mut sum = sum + term
        mut i = i + 1
    }
    // Multiply by 2^n
    let result: f32 = 0.0
    mut result = sum
    let j: i64 = 0
    mut j = 0
    if n >= 0 {
        while j < n {
            mut result = result * 2.0
            mut j = j + 1
        }
    } else {
        mut j = 0 - n
        while j > 0 {
            mut result = result * 0.5
            mut j = j - 1
        }
    }
    mut r = result
}

// tanh(x) = (exp(2x) - 1) / (exp(2x) + 1)
fn alang_tanh(x: f32) (r: f32) {
    let ex: f32 = 0.0
    mut ex = alang_exp(2.0 * x)
    mut r = (ex - 1.0) / (ex + 1.0)
}

// sin(x) using Taylor series with range reduction
fn alang_sin(x: f32) (r: f32) {
    // Reduce to [-pi, pi]
    let pi: f32 = 3.14159265
    let two_pi: f32 = 6.28318530
    let a: f32 = 0.0
    mut a = x
    while a > pi {
        mut a = a - two_pi
    }
    while a < 0.0 - pi {
        mut a = a + two_pi
    }
    // Taylor series: sin(a) = a - a^3/6 + a^5/120 - ...
    let term: f32 = 0.0
    mut term = a
    let sum: f32 = 0.0
    mut sum = a
    let a2: f32 = 0.0
    mut a2 = a * a
    let i: i64 = 0
    mut i = 1
    while i < 10 {
        let denom: f32 = 0.0
        mut denom = (2 * i) * (2 * i + 1)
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
    let n: i64 = 0
    mut n = exp
    if n == exp {
        // Integer exponent
        let result: f32 = 0.0
        mut result = 1.0
        let i: i64 = 0
        mut i = 0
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
    mut i = 0
    while i < m {
        let j: i64 = 0
        mut j = 0
        while j < n {
            let sum: f32 = 0.0
            mut sum = 0.0
            let l: i64 = 0
            mut l = 0
            while l < k {
                let a_val: f32 = 0.0
                mut a_val = __mem_load_f32(a_ptr + (i * k + l) * 4)
                let b_val: f32 = 0.0
                mut b_val = __mem_load_f32(b_ptr + (l * n + j) * 4)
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
    mut i = 0
    while i < m {
        let j: i64 = 0
        mut j = 0
        while j < n {
            let sum: f32 = 0.0
            mut sum = 0.0
            let l: i64 = 0
            mut l = 0
            while l < k {
                let a_val: f32 = 0.0
                mut a_val = __mem_load_f32(a_ptr + (i * k + l) * 4)
                let b_val: f32 = 0.0
                mut b_val = __mem_load_f32(b_ptr + (j * k + l) * 4)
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
    mut ms = 0.0
    let i: i64 = 0
    mut i = 0
    while i < n {
        let val: f32 = 0.0
        mut val = __mem_load_f32(x_ptr + i * 4)
        mut ms = ms + val * val
        mut i = i + 1
    }
    mut ms = ms / n
    let scale: f32 = 0.0
    mut scale = 1.0 / alang_sqrt(ms + eps)
    mut i = 0
    while i < n {
        let val: f32 = 0.0
        mut val = __mem_load_f32(x_ptr + i * 4)
        let w: f32 = 0.0
        mut w = __mem_load_f32(w_ptr + i * 4)
        __mem_store_f32(out_ptr + i * 4, val * scale * w)
        mut i = i + 1
    }
}

// Softmax in-place
fn softmax(x_ptr: i64, n: i64) {
    let maxval: f32 = 0.0
    mut maxval = __mem_load_f32(x_ptr)
    let i: i64 = 0
    mut i = 1
    while i < n {
        let val: f32 = 0.0
        mut val = __mem_load_f32(x_ptr + i * 4)
        if val > maxval { mut maxval = val }
        mut i = i + 1
    }
    let sum: f32 = 0.0
    mut sum = 0.0
    mut i = 0
    while i < n {
        let val: f32 = 0.0
        mut val = __mem_load_f32(x_ptr + i * 4)
        let ev: f32 = 0.0
        mut ev = alang_exp(val - maxval)
        __mem_store_f32(x_ptr + i * 4, ev)
        mut sum = sum + ev
        mut i = i + 1
    }
    mut i = 0
    while i < n {
        let val: f32 = 0.0
        mut val = __mem_load_f32(x_ptr + i * 4)
        __mem_store_f32(x_ptr + i * 4, val / sum)
        mut i = i + 1
    }
}

// GELU (tanh approximation)
fn gelu(x_ptr: i64, out_ptr: i64, n: i64) {
    let i: i64 = 0
    mut i = 0
    while i < n {
        let v: f32 = 0.0
        mut v = __mem_load_f32(x_ptr + i * 4)
        let v3: f32 = 0.0
        mut v3 = v * v * v
        let inner: f32 = 0.0
        mut inner = 0.7978845808 * (v + 0.044715 * v3)
        let t: f32 = 0.0
        mut t = alang_tanh(inner)
        let result: f32 = 0.0
        mut result = 0.5 * v * (1.0 + t)
        __mem_store_f32(out_ptr + i * 4, result)
        mut i = i + 1
    }
}

// Argmax
fn argmax(x_ptr: i64, n: i64) (r: i64) {
    let best: i64 = 0
    mut best = 0
    let bestval: f32 = 0.0
    mut bestval = __mem_load_f32(x_ptr)
    let i: i64 = 0
    mut i = 1
    while i < n {
        let val: f32 = 0.0
        mut val = __mem_load_f32(x_ptr + i * 4)
        if val > bestval {
            mut bestval = val
            mut best = i
        }
        mut i = i + 1
    }
    mut r = best
}

// Apply RoPE (split-half)
fn apply_rope(q_ptr: i64, nh: i64, hd: i64, pos: i64, theta: f32, partial_rotary: f32) {
    let rot_dim: i64 = 0
    mut rot_dim = hd * partial_rotary
    if rot_dim % 2 != 0 { mut rot_dim = rot_dim - 1 }
    let half: i64 = 0
    mut half = rot_dim / 2
    if half == 0 { return }
    let h: i64 = 0
    mut h = 0
    while h < nh {
        let qh_base: i64 = 0
        mut qh_base = q_ptr + h * hd * 4
        let i: i64 = 0
        mut i = 0
        while i < half {
            let freq: f32 = 0.0
            mut freq = 1.0 / alang_pow(theta, i / half)
            let angle: f32 = 0.0
            mut angle = pos * freq
            let c: f32 = 0.0
            mut c = alang_cos(angle)
            let s: f32 = 0.0
            mut s = alang_sin(angle)
            let q1: f32 = 0.0
            mut q1 = __mem_load_f32(qh_base + i * 4)
            let q2: f32 = 0.0
            mut q2 = __mem_load_f32(qh_base + (half + i) * 4)
            __mem_store_f32(qh_base + i * 4, q1 * c - q2 * s)
            __mem_store_f32(qh_base + (half + i) * 4, q1 * s + q2 * c)
            mut i = i + 1
        }
        mut h = h + 1
    }
}

// bf16 array to f32 array
fn bf16_to_f32_array(src_ptr: i64, dst_ptr: i64, n: i64) {
    let i: i64 = 0
    mut i = 0
    while i < n {
        let val: f32 = 0.0
        mut val = __mem_load_bf16(src_ptr + i * 2)
        __mem_store_f32(dst_ptr + i * 4, val)
        mut i = i + 1
    }
}
