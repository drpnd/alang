// lib/mlx.al: arrays on Apple's GPU (Metal) with MLX, for programs in
// alang on macOS (Apple silicon).
//
// An MlxArray is an array of numbers of one or more dimensions that MLX
// keeps in the memory that the CPU and the GPU share.  Operations on them
// (add, matmul, exp, sum, softmax, ...) are lazy, as in MLX: each makes a
// new array, and the GPU computes when a result is read or evaluated.
// Kernels of Metal Shading Language that the program writes run on them
// too (MlxKernel).
//
//   import "lib/mlx.al"
//
//   fn main() (r: i64) {
//       let a = mlx_array([1.0, 2.0, 3.0, 4.0], [2, 2])
//       let b = mlx_random_normal([2, 2], 7)
//       let c = a.matmul(b).add(mlx_scalar(1.0)).exp()
//       let out = c.values()                  // a [f32] of 4, row by row
//       println(c.sum().item())
//       if !mlx_ok() { println(mlx_error()) }
//       mut r = 0
//   }
//
// Build such a program with tools/mlx/build.sh PROGRAM.al OUT: it
// compiles it for the C library (--libc, the calling convention of C for
// the extern fn below) and links it with tools/mlx/alang_mlx.cpp and
// MLX's libmlx (in ~/.alang/mlx, which tools/mlx/install.sh builds from
// MLX's source, Homebrew's or MacPorts' mlx, or MLX_PREFIX).
//
// The arrays live in the C++ side; an MlxArray holds the number of one.
// a.free() gives one back, and a mark does that for many:
//
//   let m = mlx_mark()
//   ... many arrays ...
//   result.keep()                             // stays
//   mlx_release(m)                            // all the others made since m
//
// For models: arrays from the bytes of a mapped file (mlx_from_bytes),
// matrices in fewer bits (mlx_quantize, x.qmatmul), the rotation of
// positions (a.rope), attention (mlx_sdpa), a cache that grows in place
// (a.slice_update) and the gated units of an MLP (a.geglu, a.swiglu):
// the engine of lib/llm on the GPU (lib/llm/mlx_engine.al) is written
// with them.
//
// A call that fails (shapes that do not fit, a kernel that does not
// compile, a freed array) gives the array 0 and keeps the reason, which
// mlx_error() gives; operations on the array 0 fail in turn, so a chain
// can be checked once at its end with mlx_ok().  Element types: MLX_F32
// (the default), MLX_F16, MLX_BF16, MLX_I32, MLX_U32, MLX_BOOL, MLX_I64,
// MLX_U8.  Values go in and out as f32 ([f32]) or i32 ([i32]).
//
// Import it as import "lib/mlx.al".

import "lib/str.al"
import "lib/buf.al"

// The element types (their numbers in tools/mlx/alang_mlx.cpp).
const MLX_F32 = 0
const MLX_F16 = 1
const MLX_BF16 = 2
const MLX_I32 = 3
const MLX_U32 = 4
const MLX_BOOL = 5
const MLX_I64 = 6
const MLX_U8 = 7

// Every element at once, for the reductions.
const MLX_ALL = -1000

// The operations of two arrays, of one, and the reductions (amx_op2,
// amx_op1, amx_reduce).
const MLX_ADD = 0
const MLX_SUB = 1
const MLX_MUL = 2
const MLX_DIV = 3
const MLX_MATMUL = 4
const MLX_MAXIMUM = 5
const MLX_MINIMUM = 6
const MLX_POW = 7
const MLX_EQ = 8
const MLX_LT = 9
const MLX_GT = 10
const MLX_LE = 11
const MLX_GE = 12
const MLX_NE = 13
const MLX_MOD = 14
const MLX_GEGLU = 15    // gelu_tanh(a) * b
const MLX_SWIGLU = 16   // silu(a) * b

const MLX_NEG = 0
const MLX_EXP = 1
const MLX_LOG = 2
const MLX_SQRT = 3
const MLX_RSQRT = 4
const MLX_TANH = 5
const MLX_SIGMOID = 6
const MLX_ABS = 7
const MLX_SIN = 8
const MLX_COS = 9
const MLX_SQUARE = 10
const MLX_FLOOR = 11
const MLX_ERF = 12
const MLX_RELU = 13
const MLX_SILU = 14
const MLX_GELU = 15
const MLX_RECIPROCAL = 16
const MLX_ROUND = 17
const MLX_NOT = 18
const MLX_GELU_TANH = 19

const MLX_SUM = 0
const MLX_MEAN = 1
const MLX_MAX = 2
const MLX_MIN = 3
const MLX_ARGMAX = 4
const MLX_ARGMIN = 5
const MLX_PROD = 6
const MLX_LOGSUMEXP = 7

// The functions of tools/mlx/alang_mlx.cpp.  Each says needs(mlx): a
// node of a graph that calls one runs on a host that has MLX (SYNTAX.md,
// "The hosts that a node needs"), and code that may run elsewhere asks
// host_has("mlx") of lib/host.al first.  Those that make, compute, read
// and free arrays say repeatable: the same arguments give the same
// array, so a node of a graph that says memo may call them (SYNTAX.md,
// "The store in a graph"); its key has the name of the chip, which names
// the GPU.  Those that say or change how the machine computes (the GPU or
// the CPU, TF32, the limits) and those that read or write files do not.
extern fn amx_gpu() (r: i64) needs(mlx)
extern fn amx_use_gpu(on: i64) (r: i64) needs(mlx)
extern fn amx_fast_f32(on: i64) (r: i64) needs(mlx)
extern fn amx_info(key: string) (r: string) needs(mlx)
extern fn amx_memory(which: i64) (r: i64) needs(mlx)
extern fn amx_error() (r: string) repeatable needs(mlx)
extern fn amx_clear() repeatable needs(mlx)
extern fn amx_free(h: i64) repeatable needs(mlx)
extern fn amx_mark() (r: i64) repeatable needs(mlx)
extern fn amx_release(mark: i64) (r: i64) repeatable needs(mlx)
extern fn amx_keep(h: i64) repeatable needs(mlx)
extern fn amx_count() (r: i64) needs(mlx)
extern fn amx_from_f32(data: [f32], shape: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_from_i32(data: [i32], shape: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_scalar(x: f64, t: i64) (r: i64) repeatable needs(mlx)
extern fn amx_fill(shape: [i64], what: i64, x: f64, t: i64) (r: i64) repeatable needs(mlx)
extern fn amx_arange(start: f64, stop: f64, step: f64, t: i64) (r: i64) repeatable needs(mlx)
extern fn amx_eye(n: i64, t: i64) (r: i64) repeatable needs(mlx)
extern fn amx_random(shape: [i64], what: i64, a: f64, b: f64, seed: i64) (r: i64) repeatable needs(mlx)
extern fn amx_load(path: string) (r: i64) needs(mlx)
extern fn amx_save(h: i64, path: string) (r: i64) needs(mlx)
extern fn amx_eval(h: i64) (r: i64) repeatable needs(mlx)
extern fn amx_to_f32(h: i64, out: [f32]) (r: i64) repeatable needs(mlx)
extern fn amx_to_i32(h: i64, out: [i32]) (r: i64) repeatable needs(mlx)
extern fn amx_item(h: i64) (r: f64) repeatable needs(mlx)
extern fn amx_shape(h: i64, out: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_size(h: i64) (r: i64) repeatable needs(mlx)
extern fn amx_dtype(h: i64) (r: i64) repeatable needs(mlx)
extern fn amx_op2(op: i64, a: i64, b: i64) (r: i64) repeatable needs(mlx)
extern fn amx_op1(op: i64, a: i64) (r: i64) repeatable needs(mlx)
extern fn amx_reduce(op: i64, a: i64, axis: i64, keep: i64) (r: i64) repeatable needs(mlx)
extern fn amx_softmax(a: i64, axis: i64) (r: i64) repeatable needs(mlx)
extern fn amx_where(c: i64, a: i64, b: i64) (r: i64) repeatable needs(mlx)
extern fn amx_astype(a: i64, t: i64) (r: i64) repeatable needs(mlx)
extern fn amx_reshape(a: i64, shape: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_transpose(a: i64, axes: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_expand(a: i64, axis: i64) (r: i64) repeatable needs(mlx)
extern fn amx_slice(a: i64, start: [i64], stop: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_take(a: i64, idx: i64, axis: i64) (r: i64) repeatable needs(mlx)
extern fn amx_concat(hs: [i64], axis: i64) (r: i64) repeatable needs(mlx)
extern fn amx_norm(kind: i64, x: i64, w: i64, b: i64, eps: f64) (r: i64) repeatable needs(mlx)
extern fn amx_version() (r: string) needs(mlx)
extern fn amx_limit(which: i64, bytes: i64) (r: i64) needs(mlx)
extern fn amx_eval_all(hs: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_from_bytes(data: [u8], shape: [i64], t: i64) (r: i64) repeatable needs(mlx)
extern fn amx_slice_update(a: i64, u: i64, start: [i64], stop: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_rope(x: i64, dims: i64, traditional: i64, base: f64, scale: f64, offset: i64, freqs: i64) (r: i64) repeatable needs(mlx)
extern fn amx_sdpa(q: i64, k: i64, v: i64, scale: f64, mask: i64, causal: i64) (r: i64) repeatable needs(mlx)
extern fn amx_quantize(w: i64, group: i64, bits: i64, out: [i64]) (r: i64) repeatable needs(mlx)
extern fn amx_qmatmul(x: i64, w: i64, s: i64, b: i64, transpose: i64, group: i64, bits: i64) (r: i64) repeatable needs(mlx)
extern fn amx_dequantize(w: i64, s: i64, b: i64, group: i64, bits: i64) (r: i64) repeatable needs(mlx)
extern fn amx_kernel(name: string, inputs: string, outputs: string, source: string, header: string) (r: i64) repeatable needs(mlx)
extern fn amx_kernel_run(k: i64, ins: [i64], shapes: [i64], types: [i64], grid: [i64], group: [i64],
                         templ: string, outs: [i64]) (r: i64) repeatable needs(mlx)

// An array of MLX: the number of it in the C++ side, 0 for none.
struct MlxArray {
    id: i64
}

// A kernel of Metal Shading Language (mlx_kernel).
struct MlxKernel {
    id: i64,
    outputs: i64        // how many outputs it has
}

// === The machine ===

// true when the arrays are computed on the GPU (Metal).
fn mlx_gpu() (yes: bool) { mut yes = amx_gpu() == 1 }

// Compute on the GPU (true) or the CPU (false): true when it can.
fn mlx_use_gpu(on: bool) (ok: bool) {
    let k: i64 = 0
    if on { mut k = 1 }
    mut ok = amx_use_gpu(k) == 0
}

// Products of matrices in f32 with TF32 (true): two to four times as fast
// where the GPU has neural accelerators (M5 and later, MLX 0.30 and
// later), with 10 bits of the fraction for each product instead of 23.  Without it
// (the default; the variable MLX_ENABLE_TF32 of the environment sets it
// too) f32 is f32.  true when this MLX has the choice.
fn mlx_fast_f32(on: bool) (ok: bool) {
    let k: i64 = 0
    if on { mut k = 1 }
    mut ok = amx_fast_f32(k) == 0
}

// The name of the GPU, such as "Apple M5 Max".
fn mlx_device_name() (r: string) { mut r = amx_info("device_name") }

// A value of the GPU's description by its name in MLX (architecture,
// memory_size, max_recommended_working_set_size, ...), as text.
fn mlx_device_info(key: string) (r: string) { mut r = amx_info(key) }

// Bytes in arrays now, and the most since the start or mlx_reset_peak().
fn mlx_memory() (r: i64) { mut r = amx_memory(0) }
fn mlx_peak_memory() (r: i64) { mut r = amx_memory(1) }
fn mlx_reset_peak() { let k = amx_memory(2) }

// Give the buffers that MLX keeps for later back to the system.
fn mlx_clear_cache() { let k = amx_memory(4) }

// The version of MLX, such as "0.32.5".
fn mlx_version() (r: string) { mut r = amx_version() }

// Limits of memory, in bytes; each gives the limit before (-1 on a
// failure).  The cache: buffers of freed arrays that MLX keeps for the
// next ones (mlx_clear_cache gives them back now).  The memory: above it
// MLX waits for the work that runs before it makes more arrays.  Wired:
// the memory of the arrays that the system may not page out (0: none).
fn mlx_set_cache_limit(bytes: i64) (old: i64) { mut old = amx_limit(0, bytes) }
fn mlx_set_memory_limit(bytes: i64) (old: i64) { mut old = amx_limit(1, bytes) }
fn mlx_set_wired_limit(bytes: i64) (old: i64) { mut old = amx_limit(2, bytes) }

// The reason of the last failure, "" when none came since mlx_clear().
fn mlx_error() (r: string) { mut r = amx_error() }
fn mlx_ok() (yes: bool) { mut yes = str_len(amx_error()) == 0 }
fn mlx_clear() { amx_clear() }

// The number the next array will get: mlx_release(mark) frees every array
// made from then on but those kept (a.keep()); how many it freed.
fn mlx_mark() (r: i64) { mut r = amx_mark() }
fn mlx_release(mark: i64) (r: i64) { mut r = amx_release(mark) }

// How many arrays the C++ side holds.
fn mlx_count() (r: i64) { mut r = amx_count() }

// === Making arrays ===

// The values in an array of the shape (row by row; the product of the
// shape is data.len).
fn mlx_array(data: [f32], shape: [i64]) (r: MlxArray) {
    mut r = MlxArray { id: amx_from_f32(data, shape) }
}

fn mlx_array_i32(data: [i32], shape: [i64]) (r: MlxArray) {
    mut r = MlxArray { id: amx_from_i32(data, shape) }
}

// An array of one element, of the type f32 (mlx_scalar_of for others).
fn mlx_scalar(x: f64) (r: MlxArray) { mut r = MlxArray { id: amx_scalar(x, MLX_F32) } }
fn mlx_scalar_of(x: f64, t: i64) (r: MlxArray) { mut r = MlxArray { id: amx_scalar(x, t) } }

fn mlx_zeros(shape: [i64]) (r: MlxArray) { mut r = MlxArray { id: amx_fill(shape, 0, 0.0, MLX_F32) } }
// (zeros of the type t: MLX_BF16, MLX_F32, ...)
fn mlx_zeros_of(shape: [i64], t: i64) (r: MlxArray) { mut r = MlxArray { id: amx_fill(shape, 0, 0.0, t) } }
fn mlx_ones(shape: [i64]) (r: MlxArray) { mut r = MlxArray { id: amx_fill(shape, 1, 0.0, MLX_F32) } }
fn mlx_full(shape: [i64], x: f64) (r: MlxArray) { mut r = MlxArray { id: amx_fill(shape, 2, x, MLX_F32) } }

// start, start + step, ... below stop.
fn mlx_arange(start: f64, stop: f64, step: f64) (r: MlxArray) {
    mut r = MlxArray { id: amx_arange(start, stop, step, MLX_F32) }
}

// The identity matrix of n rows.
fn mlx_eye(n: i64) (r: MlxArray) { mut r = MlxArray { id: amx_eye(n, MLX_F32) } }

// Random values from the seed: normal (mean 0, deviation 1) and uniform
// in [lo, hi).
fn mlx_random_normal(shape: [i64], seed: i64) (r: MlxArray) {
    mut r = MlxArray { id: amx_random(shape, 0, 0.0, 1.0, seed) }
}

fn mlx_random_uniform(shape: [i64], lo: f64, hi: f64, seed: i64) (r: MlxArray) {
    mut r = MlxArray { id: amx_random(shape, 1, lo, hi, seed) }
}

// The array of a file of NumPy (.npy), which numpy.load reads too.
fn mlx_load(path: string) (r: MlxArray) { mut r = MlxArray { id: amx_load(path) } }

// An array of the type t (MLX_BF16, MLX_F32, ...) from the bytes of its
// elements as they lie in memory, row by row: the weights of a file that
// the program mapped (lib/llm/safetensors.al).  data.len is the product of
// the shape times the size of an element; the bytes are copied.
fn mlx_from_bytes(data: [u8], shape: [i64], t: i64) (r: MlxArray) {
    mut r = MlxArray { id: amx_from_bytes(data, shape, t) }
}

// Compute the arrays now, together (one pass for what they share): true
// when that worked.
fn mlx_eval_all(xs: [MlxArray]) (ok: bool) {
    let hs = make([i64], xs.len)
    for i in 0..xs.len { mut hs[i] = xs[i].id }
    mut ok = amx_eval_all(hs) == 0
    free(hs)
}

// Attention: softmax(q k^T scale + mask) v for the queries q [B, H, T, D]
// and the keys and values k, v [B, Hk, L, D], where H is a multiple of Hk
// (query head h takes key head h / (H / Hk)).  mask is added to the
// scores: [T, L] or a shape that broadcasts to [B, H, T, L] (-inf: not
// seen), or of MLX_BOOL (false: not seen); MlxArray { id: 0 }: none.
// The result has the shape of q.
fn mlx_sdpa(q: MlxArray, k: MlxArray, v: MlxArray, scale: f64, mask: MlxArray) (r: MlxArray) {
    mut r = MlxArray { id: amx_sdpa(q.id, k.id, v.id, scale, mask.id, 0) }
}

// The same where query t sees the keys up to L - T + t: the last T
// positions are the queries'.
fn mlx_sdpa_causal(q: MlxArray, k: MlxArray, v: MlxArray, scale: f64) (r: MlxArray) {
    mut r = MlxArray { id: amx_sdpa(q.id, k.id, v.id, scale, 0, 1) }
}

// A matrix in fewer bits (mlx_quantize): its weights packed, and a scale
// and a bias for every group of weights of a row (w = scale * q + bias).
struct MlxQuant {
    w: MlxArray,
    scales: MlxArray,
    biases: MlxArray,
    group: i64,         // weights of a group: 32, 64 or 128
    bits: i64           // 2, 3, 4, 5, 6 or 8
}

// w [..., N] (N a multiple of group) in bits, with a scale and a bias of
// the type of w for every group weights along the last axis.  A failure
// gives arrays 0.
fn mlx_quantize(w: MlxArray, group: i64, bits: i64) (r: MlxQuant) {
    let out = make([i64], 3)
    let n = amx_quantize(w.id, group, bits, out)
    mut r = MlxQuant { w: MlxArray { id: 0 }, scales: MlxArray { id: 0 }, biases: MlxArray { id: 0 }, group: group, bits: bits }
    if n == 3 {
        mut r.w = MlxArray { id: out[0] }
        mut r.scales = MlxArray { id: out[1] }
        mut r.biases = MlxArray { id: out[2] }
    }
    free(out)
}

impl MlxQuant {
    fn ok(self) (yes: bool) { mut yes = self.w.id != 0 && self.scales.id != 0 }

    // The weights as floats again (the type of the scales).
    fn dequantize(self) (r: MlxArray) {
        mut r = MlxArray { id: amx_dequantize(self.w.id, self.scales.id, self.biases.id, self.group, self.bits) }
    }

    // Its three arrays stay when a mark is released; or are freed.
    fn keep(self) (r: MlxQuant) {
        amx_keep(self.w.id)
        amx_keep(self.scales.id)
        amx_keep(self.biases.id)
        mut r = self
    }

    fn free(self) {
        amx_free(self.w.id)
        amx_free(self.scales.id)
        amx_free(self.biases.id)
    }

    // Its arrays, to compute them now (mlx_eval_all).
    fn parts(self) (r: [MlxArray]) {
        mut r = make([MlxArray], 3)
        mut r[0] = self.w
        mut r[1] = self.scales
        mut r[2] = self.biases
    }
}

// The arrays end to end along axis.
fn mlx_concat(xs: [MlxArray], axis: i64) (r: MlxArray) {
    let hs = make([i64], xs.len)
    for i in 0..xs.len { mut hs[i] = xs[i].id }
    mut r = MlxArray { id: amx_concat(hs, axis) }
    free(hs)
}

// Where c is true, a; else b.
fn mlx_where(c: MlxArray, a: MlxArray, b: MlxArray) (r: MlxArray) {
    mut r = MlxArray { id: amx_where(c.id, a.id, b.id) }
}

impl MlxArray {
    // === Reading ===

    // true when the array is there (the call that made it did not fail).
    fn ok(self) (yes: bool) { mut yes = self.id != 0 }

    // Compute it now: true when that worked.
    fn eval(self) (ok: bool) { mut ok = amx_eval(self.id) == 0 }

    // The elements as f32 into out, row by row (at most out.len): how
    // many the array has, or -1.
    fn read(self, out: [f32]) (n: i64) { mut n = amx_to_f32(self.id, out) }
    fn read_i32(self, out: [i32]) (n: i64) { mut n = amx_to_i32(self.id, out) }

    // The elements in a new [f32] (empty on a failure).
    fn values(self) (r: [f32]) {
        let n = amx_size(self.id)
        if n < 0 { mut n = 0 }
        mut r = make([f32], n)
        let k = amx_to_f32(self.id, r)
    }

    // The one element of an array of one.
    fn item(self) (x: f64) { mut x = amx_item(self.id) }

    // The dimensions, in a new [i64].
    fn shape(self) (r: [i64]) {
        let n = amx_shape(self.id, make([i64], 0))
        if n < 0 { mut n = 0 }
        mut r = make([i64], n)
        let k = amx_shape(self.id, r)
    }

    fn ndim(self) (n: i64) { mut n = amx_shape(self.id, make([i64], 0)) }

    // Dimension i (from the end when negative).
    fn dim(self, i: i64) (n: i64) {
        let s = self.shape()
        mut n = -1
        let k = i
        if k < 0 { mut k = s.len + k }
        if k >= 0 && k < s.len { mut n = s[k] }
        free(s)
    }

    fn size(self) (n: i64) { mut n = amx_size(self.id) }
    fn dtype(self) (t: i64) { mut t = amx_dtype(self.id) }

    // Write it to a file of NumPy (.npy): true when that worked.
    fn save(self, path: string) (ok: bool) { mut ok = amx_save(self.id, path) == 0 }

    // === Its life ===

    fn free(self) { amx_free(self.id) }

    // It stays when a mark is released.
    fn keep(self) (r: MlxArray) {
        amx_keep(self.id)
        mut r = self
    }

    // === Element by element, with the broadcasting of MLX ===

    fn add(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_ADD, self.id, o.id) } }
    fn sub(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_SUB, self.id, o.id) } }
    fn mul(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_MUL, self.id, o.id) } }
    fn div(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_DIV, self.id, o.id) } }
    fn maximum(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_MAXIMUM, self.id, o.id) } }
    fn minimum(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_MINIMUM, self.id, o.id) } }
    fn pow(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_POW, self.id, o.id) } }
    fn rem(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_MOD, self.id, o.id) } }

    // A number with each element: a.add_s(1.0) is a + 1.
    fn add_s(self, x: f64) (r: MlxArray) { mut r = self.op2_s(MLX_ADD, x) }
    fn sub_s(self, x: f64) (r: MlxArray) { mut r = self.op2_s(MLX_SUB, x) }
    fn mul_s(self, x: f64) (r: MlxArray) { mut r = self.op2_s(MLX_MUL, x) }
    fn div_s(self, x: f64) (r: MlxArray) { mut r = self.op2_s(MLX_DIV, x) }

    fn op2_s(self, op: i64, x: f64) (r: MlxArray) {
        let t = amx_dtype(self.id)
        if t < 0 { mut t = MLX_F32 }
        let s = amx_scalar(x, t)
        mut r = MlxArray { id: amx_op2(op, self.id, s) }
        amx_free(s)
    }

    // Comparisons: arrays of MLX_BOOL.
    fn eq(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_EQ, self.id, o.id) } }
    fn lt(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_LT, self.id, o.id) } }
    fn gt(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_GT, self.id, o.id) } }
    fn le(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_LE, self.id, o.id) } }
    fn ge(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_GE, self.id, o.id) } }
    fn ne(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_NE, self.id, o.id) } }

    fn neg(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_NEG, self.id) } }
    fn exp(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_EXP, self.id) } }
    fn log(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_LOG, self.id) } }
    fn sqrt(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_SQRT, self.id) } }
    fn rsqrt(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_RSQRT, self.id) } }
    fn tanh(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_TANH, self.id) } }
    fn sigmoid(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_SIGMOID, self.id) } }
    fn abs(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_ABS, self.id) } }
    fn sin(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_SIN, self.id) } }
    fn cos(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_COS, self.id) } }
    fn square(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_SQUARE, self.id) } }
    fn floor(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_FLOOR, self.id) } }
    fn round(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_ROUND, self.id) } }
    fn erf(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_ERF, self.id) } }
    fn relu(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_RELU, self.id) } }
    // GELU of the tanh: x/2 (1 + tanh(sqrt(2/pi) (x + 0.044715 x^3))), as
    // gelu_pytorch_tanh
    fn gelu_tanh(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_GELU_TANH, self.id) } }
    // The gated units of an MLP: gelu_tanh(a) * b and silu(a) * b, each
    // one kernel of the GPU.
    fn geglu(self, b: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_GEGLU, self.id, b.id) } }
    fn swiglu(self, b: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_SWIGLU, self.id, b.id) } }
    fn silu(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_SILU, self.id) } }
    fn gelu(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_GELU, self.id) } }
    fn recip(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_RECIPROCAL, self.id) } }
    fn not(self) (r: MlxArray) { mut r = MlxArray { id: amx_op1(MLX_NOT, self.id) } }

    // The elements as another type.
    fn as_type(self, t: i64) (r: MlxArray) { mut r = MlxArray { id: amx_astype(self.id, t) } }

    // === Matrices ===

    // The product of matrices (the last two dimensions; the others are
    // batches, broadcast).
    fn matmul(self, o: MlxArray) (r: MlxArray) { mut r = MlxArray { id: amx_op2(MLX_MATMUL, self.id, o.id) } }

    // The dimensions reversed (the transposed matrix), or in the order of
    // axes.
    fn t(self) (r: MlxArray) {
        mut r = MlxArray { id: amx_transpose(self.id, make([i64], 0)) }
    }

    fn transpose(self, axes: [i64]) (r: MlxArray) { mut r = MlxArray { id: amx_transpose(self.id, axes) } }

    // The same elements in another shape (one dimension may be -1).
    fn reshape(self, shape: [i64]) (r: MlxArray) { mut r = MlxArray { id: amx_reshape(self.id, shape) } }

    // A dimension of 1 at axis.
    fn expand(self, axis: i64) (r: MlxArray) { mut r = MlxArray { id: amx_expand(self.id, axis) } }

    // The part from start up to stop, a number for every dimension.
    fn slice(self, start: [i64], stop: [i64]) (r: MlxArray) {
        mut r = MlxArray { id: amx_slice(self.id, start, stop) }
    }

    // A new array: this one with the part from start up to stop replaced
    // by u (of that shape).  When this array's handle is freed before the
    // new one is computed, the new one takes its memory: a cache that grows
    // in place (free the old handle, keep the new).
    fn slice_update(self, u: MlxArray, start: [i64], stop: [i64]) (r: MlxArray) {
        mut r = MlxArray { id: amx_slice_update(self.id, u.id, start, stop) }
    }

    // Rows i (an array of MLX_I32) along axis.
    fn take(self, idx: MlxArray, axis: i64) (r: MlxArray) {
        mut r = MlxArray { id: amx_take(self.id, idx.id, axis) }
    }

    // === Reductions (axis MLX_ALL: all elements) ===

    fn sum(self) (r: MlxArray) { mut r = MlxArray { id: amx_reduce(MLX_SUM, self.id, MLX_ALL, 0) } }
    fn mean(self) (r: MlxArray) { mut r = MlxArray { id: amx_reduce(MLX_MEAN, self.id, MLX_ALL, 0) } }
    fn max(self) (r: MlxArray) { mut r = MlxArray { id: amx_reduce(MLX_MAX, self.id, MLX_ALL, 0) } }
    fn min(self) (r: MlxArray) { mut r = MlxArray { id: amx_reduce(MLX_MIN, self.id, MLX_ALL, 0) } }

    // OP (MLX_SUM, MLX_MEAN, MLX_MAX, MLX_MIN, MLX_ARGMAX, MLX_ARGMIN,
    // MLX_PROD, MLX_LOGSUMEXP) over axis, which stays as a dimension of 1
    // when keep.
    fn reduce(self, op: i64, axis: i64, keep: bool) (r: MlxArray) {
        let k: i64 = 0
        if keep { mut k = 1 }
        mut r = MlxArray { id: amx_reduce(op, self.id, axis, k) }
    }

    fn sum_axis(self, axis: i64) (r: MlxArray) { mut r = self.reduce(MLX_SUM, axis, false) }
    fn argmax(self, axis: i64) (r: MlxArray) { mut r = self.reduce(MLX_ARGMAX, axis, false) }

    // e^x / sum e^x along axis (computed in f32).
    fn softmax(self, axis: i64) (r: MlxArray) { mut r = MlxArray { id: amx_softmax(self.id, axis) } }

    // Over the last axis: x / sqrt(mean(x^2) + eps) * w; (x - mean) /
    // sqrt(var + eps) * w + b.  An array 0 for w or b: none.
    fn rms_norm(self, w: MlxArray, eps: f64) (r: MlxArray) {
        mut r = MlxArray { id: amx_norm(0, self.id, w.id, 0, eps) }
    }

    fn layer_norm(self, w: MlxArray, b: MlxArray, eps: f64) (r: MlxArray) {
        mut r = MlxArray { id: amx_norm(1, self.id, w.id, b.id, eps) }
    }

    // === For models ===

    // The rotation of positions (RoPE) of the array [..., T, D]: row t is
    // at position offset + t, and of its first dims values pair i turns by
    // the angle position * scale * base^(-2i / dims).  The pairs are (i, i +
    // dims / 2), or (2i, 2i + 1) when traditional.
    fn rope(self, dims: i64, traditional: bool, base: f64, scale: f64, offset: i64) (r: MlxArray) {
        let tr: i64 = 0
        if traditional { mut tr = 1 }
        mut r = MlxArray { id: amx_rope(self.id, dims, tr, base, scale, offset, 0) }
    }

    // The same with the angle position * scale / freqs[i] for pair i
    // (freqs: dims / 2 numbers, f32; infinity for a pair that does not
    // turn).
    fn rope_freqs(self, dims: i64, traditional: bool, scale: f64, offset: i64, freqs: MlxArray) (r: MlxArray) {
        let tr: i64 = 0
        if traditional { mut tr = 1 }
        mut r = MlxArray { id: amx_rope(self.id, dims, tr, 0.0, scale, offset, freqs.id) }
    }

    // This array times the transposed matrix of q: x q^T, the weights of a
    // layer of rows of outputs (mlx_quantize of [out, in]).  The type of
    // this array is that of the scales.
    fn qmatmul(self, q: MlxQuant) (r: MlxArray) {
        mut r = MlxArray { id: amx_qmatmul(self.id, q.w.id, q.scales.id, q.biases.id, 1, q.group, q.bits) }
    }
}

// === Kernels of Metal ===

// A kernel written in Metal Shading Language: source is the body of the
// function, whose parameters are the inputs and the outputs by these
// names (each a pointer to the elements, and NAME_shape, NAME_strides,
// NAME_ndim when the body uses them), as mx.fast.metal_kernel of MLX makes
// them; thread_position_in_grid and the other attributes of Metal are
// there when the body names them.  header is code before the function
// ("": none).  It is compiled when it first runs.
fn mlx_kernel(name: string, inputs: [string], outputs: [string], source: string, header: string) (k: MlxKernel) {
    let ins = mlx_names(inputs)
    let outs = mlx_names(outputs)
    mut k = MlxKernel { id: amx_kernel(name, ins, outs, source, header), outputs: outputs.len }
    str_free(ins)
    str_free(outs)
}

// "a,b,c" of the names, a new string.
fn mlx_names(xs: [string]) (r: string) {
    let b = make(Buf)
    for i in 0..xs.len {
        if i > 0 { buf_byte(b, ',') }
        buf_str(b, xs[i])
    }
    mut r = str_from(buf_view(b))
    buf_free(b)
    free(b)
}

impl MlxKernel {
    // Run it on the inputs with grid.x * grid.y * grid.z threads in
    // groups of group (three numbers each): one output of the shape and
    // the type (MLX_F32, ...).  templ: the template arguments of the
    // kernel, "T=f32,N=4" ("": none).
    fn run(self, ins: [MlxArray], shape: [i64], t: i64, grid: [i64], group: [i64], templ: string) (r: MlxArray) {
        let shapes = make([i64], shape.len + 1)
        mut shapes[0] = shape.len
        for i in 0..shape.len { mut shapes[i + 1] = shape[i] }
        let outs = self.run_many(ins, shapes, [t], grid, group, templ)
        mut r = MlxArray { id: 0 }
        if outs.len > 0 { mut r = outs[0] }
        free(shapes)
    }

    // The same with several outputs: shapes holds, for each, the number of
    // its dimensions and then each; types the type of each.  The outputs
    // in a new slice (empty on a failure).
    fn run_many(self, ins: [MlxArray], shapes: [i64], types: [i64], grid: [i64], group: [i64], templ: string) (r: [MlxArray]) {
        let hs = make([i64], ins.len)
        for i in 0..ins.len { mut hs[i] = ins[i].id }
        let out = make([i64], types.len)
        let n = amx_kernel_run(self.id, hs, shapes, types, grid, group, templ, out)
        if n < 0 { mut n = 0 }
        if n > out.len { mut n = out.len }
        mut r = make([MlxArray], n)
        for i in 0..n { mut r[i] = MlxArray { id: out[i] } }
        free(hs)
        free(out)
    }
}
