// ============================================================
// alang_math.al — Pure alang math primitives for LLM inference
// No C/C++ dependencies. Uses only alang builtins and libm (-lm).
//
// Implements: matmul, matmul_transpose_b, rmsnorm, softmax, gelu,
//             argmax, bf16_load, bf16_store, apply_rope
// ============================================================

// --- f32 memory helpers ---

// Load bf16 from memory (2 bytes) and convert to f32
// Uses __mem_load_bf16 compiler builtin (generates LDRH + LSL + FMOV)
fn bf16_load(ptr: i64) (r: f32) {
    mut r = __mem_load_bf16(ptr)
}

// Load f32 from memory (4 bytes)
fn f32_load(ptr: i64) (r: f32) {
    mut r = __mem_load_f32(ptr)
}

// Store f32 to memory (4 bytes)
fn f32_store(ptr: i64, val: f32) {
    __mem_store_f32(ptr, val)
}

// --- Core math operations ---

// matmul: C[m,n] = A[m,k] @ B[k,n]  (all row-major)
// a_ptr, b_ptr, c_ptr point to f32 arrays
fn matmul(a_ptr: i64, b_ptr: i64, c_ptr: i64, m: i64, k: i64, n: i64) {
    let i: i64 = 0
    mut i = 0
    while i < m {
        let j: i64 = 0
        mut j = 0
        while j < n {
            let sum: f32 = 0
            mut sum = 0
            let l: i64 = 0
            mut l = 0
            while l < k {
                let a_val: f32 = 0
                mut a_val = __mem_load_f32(a_ptr + (i * k + l) * 4)
                let b_val: f32 = 0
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

// matmul_transpose_b: C[m,n] = A[m,k] @ B^T[n,k]  (B is row-major, transposed)
// This is the most common form for linear layers: y = x @ W^T
fn matmul_transpose_b(a_ptr: i64, b_ptr: i64, c_ptr: i64, m: i64, k: i64, n: i64) {
    let i: i64 = 0
    mut i = 0
    while i < m {
        let j: i64 = 0
        mut j = 0
        while j < n {
            let sum: f32 = 0
            mut sum = 0
            let l: i64 = 0
            mut l = 0
            while l < k {
                let a_val: f32 = 0
                mut a_val = __mem_load_f32(a_ptr + (i * k + l) * 4)
                let b_val: f32 = 0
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
    // Compute mean square
    let ms: f32 = 0
    mut ms = 0
    let i: i64 = 0
    mut i = 0
    while i < n {
        let val: f32 = 0
        mut val = __mem_load_f32(x_ptr + i * 4)
        mut ms = ms + val * val
        mut i = i + 1
    }
    mut ms = ms / n
    // scale = 1 / sqrt(ms + eps)
    let scale: f32 = 0
    mut scale = 1 / __sqrtf(ms + eps)
    // out = x * scale * weight
    mut i = 0
    while i < n {
        let val: f32 = 0
        mut val = __mem_load_f32(x_ptr + i * 4)
        let w: f32 = 0
        mut w = __mem_load_f32(w_ptr + i * 4)
        __mem_store_f32(out_ptr + i * 4, val * scale * w)
        mut i = i + 1
    }
}

// Softmax in-place: x[i] = exp(x[i] - max) / sum(exp(x[i] - max))
fn softmax(x_ptr: i64, n: i64) {
    // Find max
    let maxval: f32 = 0
    mut maxval = __mem_load_f32(x_ptr)
    let i: i64 = 0
    mut i = 1
    while i < n {
        let val: f32 = 0
        mut val = __mem_load_f32(x_ptr + i * 4)
        if val > maxval {
            mut maxval = val
        }
        mut i = i + 1
    }
    // Compute exp and sum
    let sum: f32 = 0
    mut sum = 0
    mut i = 0
    while i < n {
        let val: f32 = 0
        mut val = __mem_load_f32(x_ptr + i * 4)
        let ev: f32 = 0
        mut ev = __expf(val - maxval)
        __mem_store_f32(x_ptr + i * 4, ev)
        mut sum = sum + ev
        mut i = i + 1
    }
    // Normalize
    mut i = 0
    while i < n {
        let val: f32 = 0
        mut val = __mem_load_f32(x_ptr + i * 4)
        __mem_store_f32(x_ptr + i * 4, val / sum)
        mut i = i + 1
    }
}

// GELU (tanh approximation)
// gelu(x) = 0.5 * x * (1 + tanh(0.7978845808 * (x + 0.044715 * x^3)))
fn gelu(x_ptr: i64, out_ptr: i64, n: i64) {
    let i: i64 = 0
    mut i = 0
    while i < n {
        let v: f32 = 0
        mut v = __mem_load_f32(x_ptr + i * 4)
        let v3: f32 = 0
        mut v3 = v * v * v
        let inner: f32 = 0
        mut inner = 0.7978845808 * (v + 0.044715 * v3)
        let t: f32 = 0
        mut t = __tanhf(inner)
        let result: f32 = 0
        mut result = 0.5 * v * (1 + t)
        __mem_store_f32(out_ptr + i * 4, result)
        mut i = i + 1
    }
}

// Argmax: return index of maximum value
fn argmax(x_ptr: i64, n: i64) (r: i64) {
    let best: i64 = 0
    mut best = 0
    let bestval: f32 = 0
    mut bestval = __mem_load_f32(x_ptr)
    let i: i64 = 0
    mut i = 1
    while i < n {
        let val: f32 = 0
        mut val = __mem_load_f32(x_ptr + i * 4)
        if val > bestval {
            mut bestval = val
            mut best = i
        }
        mut i = i + 1
    }
    mut r = best
}

// Apply RoPE (Rotary Position Embedding) — split-half variant
// q: [nh, hd] flattened, modifies in-place
fn apply_rope(q_ptr: i64, nh: i64, hd: i64, pos: i64, theta: f32, partial_rotary: f32) {
    let rot_dim: i64 = 0
    mut rot_dim = hd * partial_rotary
    // rot_dim must be even
    if rot_dim % 2 != 0 {
        mut rot_dim = rot_dim - 1
    }
    let half: i64 = 0
    mut half = rot_dim / 2
    if half == 0 {
        return
    }
    // Compute frequencies and apply rotation
    let h: i64 = 0
    mut h = 0
    while h < nh {
        let qh_base: i64 = 0
        mut qh_base = q_ptr + h * hd * 4
        let i: i64 = 0
        mut i = 0
        while i < half {
            // inv_freq = theta^(-i/half)
            let freq: f32 = 0
            mut freq = 1 / __powf(theta, i / half)
            // angle = pos * freq
            let angle: f32 = 0
            mut angle = pos * freq
            let c: f32 = 0
            mut c = __cosf(angle)
            let s: f32 = 0
            mut s = __sinf(angle)
            // q1 = qh[i], q2 = qh[half + i]
            let q1: f32 = 0
            mut q1 = __mem_load_f32(qh_base + i * 4)
            let q2: f32 = 0
            mut q2 = __mem_load_f32(qh_base + (half + i) * 4)
            // Rotate
            __mem_store_f32(qh_base + i * 4, q1 * c - q2 * s)
            __mem_store_f32(qh_base + (half + i) * 4, q1 * s + q2 * c)
            mut i = i + 1
        }
        mut h = h + 1
    }
}

// --- Helper: bf16 array to f32 array conversion ---
fn bf16_to_f32_array(src_ptr: i64, dst_ptr: i64, n: i64) {
    let i: i64 = 0
    mut i = 0
    while i < n {
        let val: f32 = 0
        mut val = __mem_load_bf16(src_ptr + i * 2)
        __mem_store_f32(dst_ptr + i * 4, val)
        mut i = i + 1
    }
}
