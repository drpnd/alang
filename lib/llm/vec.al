// The LLM library (lib/llm): numbers in f64 (exp64 and sincos, for
// tables of rotations and for sampling) and vectors of f32 as slices.

// === Numbers in f64 ===

let g_pi_half: f64 = 1.5707963267948966
let g_two_over_pi: f64 = 0.6366197723675814
let g_ln2: f64 = 0.6931471805599453
let g_sin: f64 = 0.0
let g_cos: f64 = 0.0

// e to the power x, for |x| below 700.
fn exp64(x: f64) (r: f64) {
    let k: i64 = 0
    if x >= 0.0 {
        mut k = __f2i(x / g_ln2 + 0.5)
    } else {
        mut k = __f2i(x / g_ln2 - 0.5)
    }
    let kf: f64 = k
    let t: f64 = x - kf * g_ln2
    // 1 + t (1 + t/2 (1 + t/3 (...))), 24 terms: |t| <= 0.35
    let p: f64 = 1.0
    let n: i64 = 24
    while n > 0 {
        let nf: f64 = n
        mut p = 1.0 + t * p / nf
        mut n = n - 1
    }
    while k > 0 {
        mut p = p * 2.0
        mut k = k - 1
    }
    while k < 0 {
        mut p = p * 0.5
        mut k = k + 1
    }
    mut r = p
}

// g_sin and g_cos of a >= 0.
fn sincos(a: f64) (r: i64) {
    let q: i64 = __f2i(a * g_two_over_pi + 0.5)
    let qf: f64 = q
    let t: f64 = a - qf * g_pi_half
    let t2: f64 = t * t
    let s: f64 = 1.0
    let c: f64 = 1.0
    let k: i64 = 9
    while k > 0 {
        let d1: f64 = (2 * k) * (2 * k + 1)
        let d2: f64 = (2 * k - 1) * (2 * k)
        mut s = 1.0 - t2 / d1 * s
        mut c = 1.0 - t2 / d2 * c
        mut k = k - 1
    }
    mut s = t * s
    let m: i64 = q % 4
    if m == 0 {
        mut g_sin = s
        mut g_cos = c
    }
    if m == 1 {
        mut g_sin = c
        mut g_cos = 0.0 - s
    }
    if m == 2 {
        mut g_sin = 0.0 - s
        mut g_cos = 0.0 - c
    }
    if m == 3 {
        mut g_sin = 0.0 - c
        mut g_cos = s
    }
    mut r = 0
}

// === Vectors as slices ===
//
// The vector kernels of the DFVM assembler take addresses and a length.
// These take slices [f32] and check that the lengths agree: a wrong part
// of a buffer stops the program with the name of the operation instead
// of reading or writing the wrong memory.

fn same_len(a: i64, b: i64, what: string) (r: i64) {
    if a != b {
        mut r = fail_about(what, ": the vectors differ in length")
    }
    mut r = 0
}

// d = a + b, d = a - b, d = a * b (element by element)
fn v_add(d: [f32], a: [f32], b: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_add")
    mut r = same_len(d.len, b.len, "v_add")
    mut r = __vec_add_f32(d.ptr, a.ptr, b.ptr, d.len)
}

fn v_sub(d: [f32], a: [f32], b: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_sub")
    mut r = same_len(d.len, b.len, "v_sub")
    mut r = __vec_sub_f32(d.ptr, a.ptr, b.ptr, d.len)
}

fn v_mul(d: [f32], a: [f32], b: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_mul")
    mut r = same_len(d.len, b.len, "v_mul")
    mut r = __vec_mul_f32(d.ptr, a.ptr, b.ptr, d.len)
}

// d = a * s
fn v_scale(d: [f32], a: [f32], s: f64) (r: i64) {
    mut r = same_len(d.len, a.len, "v_scale")
    mut r = __vec_scale_f32(d.ptr, a.ptr, s, d.len)
}

// y = y + s * x
fn v_axpy(y: [f32], s: f64, x: [f32]) (r: i64) {
    mut r = same_len(y.len, x.len, "v_axpy")
    mut r = __vec_axpy_f32(y.ptr, s, x.ptr, y.len)
}

fn v_fill(d: [f32], s: f64) (r: i64) {
    mut r = __vec_fill_f32(d.ptr, s, d.len)
}

// d = exp(a), tanh(a), gelu(a) with tanh
fn v_exp(d: [f32], a: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_exp")
    mut r = __vec_exp_f32(d.ptr, a.ptr, d.len)
}

fn v_tanh(d: [f32], a: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_tanh")
    mut r = __vec_tanh_f32(d.ptr, a.ptr, d.len)
}

fn v_gelu(d: [f32], a: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_gelu")
    mut r = __vec_gelu_tanh_f32(d.ptr, a.ptr, d.len)
}

// d = the bf16 values w as f32
fn v_from_bf16(d: [f32], w: [bf16]) (r: i64) {
    mut r = same_len(d.len, w.len, "v_from_bf16")
    mut r = __vec_bf16_to_f32(d.ptr, w.ptr, d.len)
}

// d = a rounded to bf16 (to the nearest, to even on a tie)
fn v_to_bf16(d: [bf16], a: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_to_bf16")
    let i: i64 = 0
    while i < d.len {
        mut d[i] = a[i]
        mut i = i + 1
    }
}

// d[k] = the dot product of row k of w (rows of x.len bf16) and x
fn v_matvec_bf16(d: [f32], w: [bf16], x: [f32]) (r: i64) {
    mut r = same_len(w.len, d.len * x.len, "v_matvec_bf16")
    mut r = __vec_matvec_bf16_f32(d.ptr, w.ptr, x.ptr, d.len, x.len)
}

fn v_dot(a: [f32], b: [f32]) (r: f64) {
    let c: i64 = same_len(a.len, b.len, "v_dot")
    mut r = __vec_dot_f32(a.ptr, b.ptr, a.len)
}

fn v_sum(a: [f32]) (r: f64) {
    mut r = __vec_sum_f32(a.ptr, a.len)
}

fn v_sumsq(a: [f32]) (r: f64) {
    mut r = __vec_sumsq_f32(a.ptr, a.len)
}

fn v_max(a: [f32]) (r: f64) {
    mut r = __vec_max_f32(a.ptr, a.len)
}

fn v_argmax(a: [f32]) (r: i64) {
    mut r = __vec_argmax_f32(a.ptr, a.len)
}

// n floats of new memory, with 64 bytes behind them as the buffers have
// always had.
fn f32s(n: i64) (r: [f32]) {
    mut r = make([f32], n + 16)[..n]
}

// Token b's vector of the block buffer s: n floats from b * stride.
fn tv(s: [f32], b: i64, stride: i64, n: i64) (r: [f32]) {
    mut r = s[b * stride .. b * stride + n]
}
