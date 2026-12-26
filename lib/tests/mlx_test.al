// lib/mlx.al on Apple's GPU: every operation on arrays that it writes as
// files of NumPy (.npy) into the folder of its first argument, for
// lib/tests/mlx_check.py to compute again with NumPy; and here, what
// NumPy cannot see: handles and marks, failures and their reasons, kernels
// of Metal, the CPU against the GPU.  It prints a line for each failure
// and the count; the exit status is the number of failures.
//
//   mlx_test DIR          (built by tools/mlx/build.sh)

import "lib/mlx.al"

let g_fails: i64 = 0
let g_checks: i64 = 0
let g_dir: string = ""

fn check(what: string, ok: bool) {
    mut g_checks = g_checks + 1
    if !ok {
        mut g_fails = g_fails + 1
        println(str_cat("FAIL ", what))
        if !mlx_ok() { println(str_cat("  mlx: ", mlx_error())) }
    }
}

// The array as DIR/NAME.npy.
fn out(name: string, a: MlxArray) {
    let path = str_cat(str_cat(str_cat(g_dir, "/"), name), ".npy")
    check(str_cat("save ", name), a.ok() && a.save(path))
}

fn near(a: f64, b: f64, tol: f64) (yes: bool) {
    let d = a - b
    if d < 0.0 { mut d = -d }
    let m = b
    if m < 0.0 { mut m = -m }
    if m < 1.0 { mut m = 1.0 }
    mut yes = d <= tol * m
}

fn main(args: [string]) (r: i64) {
    if args.len < 2 {
        println("usage: mlx_test DIR")
        mut r = 2
        return
    }
    mut g_dir = args[1]
    check("the GPU", mlx_gpu())
    check("the GPU's name", str_len(mlx_device_name()) > 0)
    check("the GPU's memory", str_len(mlx_device_info("memory_size")) > 0)

    // the inputs
    let x = mlx_random_normal([3, 5], 1)
    let y = mlx_random_uniform([3, 5], 0.5, 2.0, 2)
    let m1 = mlx_random_normal([4, 6], 3)
    let m2 = mlx_random_normal([6, 5], 4)
    let b1 = mlx_random_normal([2, 4, 6], 5)
    out("x", x)
    out("y", y)
    out("m1", m1)
    out("m2", m2)
    out("b1", b1)

    // two arrays
    out("add", x.add(y))
    out("sub", x.sub(y))
    out("mul", x.mul(y))
    out("div", x.div(y))
    out("maximum", x.maximum(y))
    out("minimum", x.minimum(y))
    out("pow", y.pow(x))
    out("rem", x.rem(y))
    out("eq", x.eq(x.mul_s(1.0)))
    out("lt", x.lt(y))
    out("gt", x.gt(y))
    out("le", x.le(y))
    out("ge", x.ge(y))
    out("ne", x.ne(y))
    out("add_s", x.add_s(2.5))
    out("sub_s", x.sub_s(2.5))
    out("mul_s", x.mul_s(-3.0))
    out("div_s", x.div_s(4.0))
    // broadcasting: a row to every row
    let row = mlx_array([1.0, 2.0, 3.0, 4.0, 5.0], [5])
    out("row", row)
    out("add_row", x.add(row))

    // one array
    out("neg", x.neg())
    out("exp", x.exp())
    out("log", y.log())
    out("sqrt", y.sqrt())
    out("rsqrt", y.rsqrt())
    out("tanh", x.tanh())
    out("sigmoid", x.sigmoid())
    out("abs", x.abs())
    out("sin", x.sin())
    out("cos", x.cos())
    out("square", x.square())
    out("floor", x.mul_s(3.0).floor())
    out("round", x.mul_s(3.0).round())
    out("erf", x.erf())
    out("relu", x.relu())
    out("silu", x.silu())
    out("gelu", x.gelu())
    out("recip", y.recip())
    out("not", x.lt(y).not())

    // reductions
    out("sum", x.sum())
    out("mean", x.mean())
    out("max", x.max())
    out("min", x.min())
    out("sum0", x.reduce(MLX_SUM, 0, false))
    out("sum1", x.reduce(MLX_SUM, 1, false))
    out("sum1k", x.reduce(MLX_SUM, 1, true))
    out("mean0", x.reduce(MLX_MEAN, 0, false))
    out("max1", x.reduce(MLX_MAX, 1, false))
    out("min0", x.reduce(MLX_MIN, 0, false))
    out("argmax1", x.argmax(1))
    out("argmin0", x.reduce(MLX_ARGMIN, 0, false))
    out("prod1", y.reduce(MLX_PROD, 1, false))
    out("logsumexp1", x.reduce(MLX_LOGSUMEXP, 1, false))
    out("softmax0", x.softmax(0))
    out("softmax1", x.softmax(1))
    out("softmax_last", x.softmax(-1))

    // matrices and shapes
    out("matmul", m1.matmul(m2))
    out("bmatmul", b1.matmul(m2))
    out("t", x.t())
    out("transpose", b1.transpose([2, 0, 1]))
    out("reshape", x.reshape([5, 3]))
    out("reshape_any", x.reshape([-1]))
    out("expand", x.expand(1))
    out("slice", x.slice([1, 1], [3, 4]))
    let idx = mlx_array_i32([2, 0, 2], [3])
    out("idx", idx)
    out("take0", x.take(idx, 0))
    out("take1", x.take(idx, 1))
    out("concat0", mlx_concat([x, y], 0))
    out("concat1", mlx_concat([x, y, x], 1))
    out("where", mlx_where(x.gt(y), x, y))

    // types: f16 and bf16 rounded, as f32
    out("f16", x.mul_s(1000.0).as_type(MLX_F16).as_type(MLX_F32))
    out("bf16", x.mul_s(1000.0).as_type(MLX_BF16).as_type(MLX_F32))
    out("i32", x.mul_s(10.0).as_type(MLX_I32))
    check("dtype f16", x.as_type(MLX_F16).dtype() == MLX_F16)
    check("dtype of a comparison", x.lt(y).dtype() == MLX_BOOL)

    // norms
    let w = mlx_array([0.5, 1.0, 1.5, 2.0, 2.5], [5])
    let bias = mlx_array([0.1, 0.2, 0.3, 0.4, 0.5], [5])
    out("w", w)
    out("bias", bias)
    out("rms_norm", x.rms_norm(w, 0.00001))
    out("rms_norm_plain", x.rms_norm(MlxArray { id: 0 }, 0.00001))
    out("layer_norm", x.layer_norm(w, bias, 0.00001))

    // for models: gated units, rotations, attention, caches, weights
    // in fewer bits, weights from the bytes of a file
    out("gelu_tanh", x.gelu_tanh())
    out("geglu", x.geglu(y))
    out("swiglu", x.swiglu(y))
    let h4 = mlx_random_normal([1, 2, 6, 8], 11)
    out("h4", h4)
    out("rope", h4.rope(8, false, 10000.0, 1.0, 3))
    out("rope_trad", h4.rope(8, true, 10000.0, 1.0, 3))
    out("rope_part", h4.rope(4, false, 100.0, 0.5, 0))
    let zero: f64 = 0.0
    let inf: f64 = 1.0 / zero
    let freqs = mlx_array([1.0, 7.5, f32(inf), f32(inf)], [4])
    out("rope_freqs", h4.rope_freqs(8, false, 1.0, 5, freqs))
    let q4 = mlx_random_normal([1, 4, 3, 8], 12)
    let k4 = mlx_random_normal([1, 2, 5, 8], 13)
    let v4 = mlx_random_normal([1, 2, 5, 8], 14)
    out("q4", q4)
    out("k4", k4)
    out("v4", v4)
    out("sdpa", mlx_sdpa(q4, k4, v4, 0.35, MlxArray { id: 0 }))
    out("sdpa_causal", mlx_sdpa_causal(q4, k4, v4, 0.35))
    let seen = mlx_from_bytes([1, 1, 0, 0, 1, 0, 1, 1, 1, 1, 0, 0, 0, 1, 1], [3, 5], MLX_BOOL)
    out("seen", seen)
    out("sdpa_mask", mlx_sdpa(q4, k4, v4, 0.35, seen))
    let base = mlx_zeros([2, 5])
    out("slice_update", base.slice_update(mlx_full([2, 2], 7.0), [0, 1], [2, 3]))
    let wq = mlx_random_normal([16, 64], 15)
    out("wq", wq)
    let q8 = mlx_quantize(wq, 32, 8)
    let q4b = mlx_quantize(wq, 64, 4)
    check("quantize", q8.ok() && q4b.ok() && mlx_eval_all(q8.parts()))
    out("deq8", q8.dequantize())
    out("deq4", q4b.dequantize())
    let xq = mlx_random_normal([3, 64], 16)
    out("xq", xq)
    out("qmatmul8", xq.qmatmul(q8))
    out("qmatmul4", xq.qmatmul(q4b))
    // f32 from its bytes, also where they do not start at a multiple of 4
    let fs: [f32] = [1.5, -2.25, 3.0, 1000.125, -0.0625, 6.0]
    let raw = make([u8], 25)
    let fb = view([u8], fs.ptr, 24)
    for i in 0..24 { mut raw[i + 1] = fb[i] }
    let fa = mlx_from_bytes(fb, [2, 3], MLX_F32)
    let fu = mlx_from_bytes(raw[1..], [2, 3], MLX_F32)
    let want = mlx_array(fs, [2, 3])
    check("from bytes, f32", fa.ok() && fa.sub(want).abs().max().item() == 0.0)
    check("from bytes, f32 at an odd place", fu.ok() && fu.sub(want).abs().max().item() == 0.0)
    // bf16 as the upper 16 bits of an f32: 1, 2, -3, 0.25
    let hb = mlx_from_bytes([0x80, 0x3f, 0x00, 0x40, 0x40, 0xc0, 0x80, 0x3e], [4], MLX_BF16)
    check("from bytes, bf16", hb.ok() && hb.dtype() == MLX_BF16
          && hb.as_type(MLX_F32).sub(mlx_array([1.0, 2.0, -3.0, 0.25], [4])).abs().max().item() == 0.0)
    mlx_clear()
    check("from too few bytes", !mlx_from_bytes(fb[..20], [2, 3], MLX_F32).ok())
    mlx_clear()
    check("the version of MLX", str_len(mlx_version()) > 0)
    let old = mlx_set_cache_limit(1 << 28)
    check("a limit of the cache", old >= 0 && mlx_set_cache_limit(old) == 1 << 28)

    // made from nothing
    out("arange", mlx_arange(1.0, 4.0, 0.5))
    out("eye", mlx_eye(4))
    out("full", mlx_full([2, 3], 7.25))
    out("zeros", mlx_zeros([3, 2]))
    out("ones", mlx_ones([2, 2]))
    let normal = mlx_random_normal([20000], 9)
    out("normal", normal)
    out("uniform", mlx_random_uniform([20000], -2.0, 3.0, 10))

    // what alang reads back
    let a = mlx_array([1.0, 2.0, 3.0, 4.0, 5.0, 6.0], [2, 3])
    let s = a.shape()
    check("shape", s.len == 2 && s[0] == 2 && s[1] == 3)
    check("ndim, dim, size", a.ndim() == 2 && a.dim(1) == 3 && a.dim(-2) == 2 && a.size() == 6)
    let v = a.t().values()
    check("values of the transposed", v.len == 6 && v[0] == 1.0 && v[1] == 4.0 && v[2] == 2.0 && v[5] == 6.0)
    let some = make([f32], 4)
    check("read of 4 of 6", a.read(some) == 6 && some[3] == 4.0)
    let am = make([i32], 2)
    check("argmax as i32", a.argmax(1).read_i32(am) == 2 && am[0] == 2 && am[1] == 2)
    check("item", a.sum().item() == 21.0)
    check("the same seed, the same numbers", mlx_random_normal([3, 5], 1).sub(x).abs().max().item() == 0.0)
    check("another seed, other numbers", mlx_random_normal([3, 5], 2).sub(x).abs().max().item() > 0.0)
    let back = mlx_load(str_cat(g_dir, "/x.npy"))
    check("load", back.ok() && back.sub(x).abs().max().item() == 0.0)

    // the product of matrices against alang
    let n = 33
    let k = 47
    let p = 29
    let ad = make([f32], n * k)
    let bd = make([f32], k * p)
    for i in 0..n * k { mut ad[i] = f32((i * 37 % 101) - 50) / 25.0 }
    for i in 0..k * p { mut bd[i] = f32((i * 53 % 97) - 48) / 24.0 }
    let c = mlx_array(ad, [n, k]).matmul(mlx_array(bd, [k, p])).values()
    let worst: f64 = 0.0
    for i in 0..n {
        for j in 0..p {
            let sum: f64 = 0.0
            for q in 0..k { mut sum = sum + f64(ad[i * k + q]) * f64(bd[q * p + j]) }
            let d = f64(c[i * p + j]) - sum
            if d < 0.0 { mut d = -d }
            if d > worst { mut worst = d }
        }
    }
    check(format("matmul against alang ({worst})"), worst < 0.001)

    // failures and their reasons
    mlx_clear()
    let bad = a.matmul(mlx_array([1.0, 2.0], [2, 1]))
    check("a matmul of shapes that do not fit fails", !bad.ok() && !mlx_ok())
    check("its reason", str_find(mlx_error(), "matmul", 0) >= 0)
    mlx_clear()
    check("cleared", mlx_ok())
    let chain = bad.exp().add(a)
    check("a chain after a failure fails", !chain.ok() && !mlx_ok())
    mlx_clear()
    check("a shape for other values", !mlx_array([1.0, 2.0, 3.0], [2, 2]).ok())
    mlx_clear()
    let freed = mlx_array([1.0], [1])
    freed.free()
    check("a freed array", !freed.exp().ok() && str_find(mlx_error(), "freed", 0) >= 0)
    mlx_clear()
    let nan = a.item()
    check("item of six", nan != nan && !mlx_ok())
    mlx_clear()
    check("an axis that is not there", !a.softmax(2).ok())
    mlx_clear()
    check("load of nothing", !mlx_load("/nonexistent/x.npy").ok())
    mlx_clear()

    // handles and marks
    let before = mlx_count()
    let mark = mlx_mark()
    let kept = mlx_ones([4]).add_s(1.0).keep()
    let t1 = mlx_ones([4]).mul_s(3.0)
    let t2 = t1.exp()
    check("arrays are counted", mlx_count() == before + 5)
    check("release frees all but the kept", mlx_release(mark) == 4 && mlx_count() == before + 1)
    check("the kept is there", kept.sum().item() == 8.0)
    check("the others are not", !t2.ok() || !t2.eval())
    mlx_clear()
    kept.free()

    // kernels of Metal
    let src = "uint i = thread_position_in_grid.x;\n    out[i] = a[i] * a[i] + b[i];\n"
    let kern = mlx_kernel("square_add", ["a", "b"], ["out"], src, "")
    let ka = mlx_arange(0.0, 64.0, 1.0)
    let kb = mlx_full([64], 0.5)
    let ko = kern.run([ka, kb], [64], MLX_F32, [64, 1, 1], [32, 1, 1], "")
    out("kernel", ko)
    check("a kernel of Metal", ko.ok() && ko.sum().item() == 85344.0 + 32.0)
    // a template argument and two outputs
    let tsrc = "uint i = thread_position_in_grid.x;\n    T v = a[i];\n    lo[i] = v - T(K);\n    hi[i] = v + T(K);\n"
    let tk = mlx_kernel("around", ["a"], ["lo", "hi"], tsrc, "")
    let two = tk.run_many([ka], [1, 64, 1, 64], [MLX_F32, MLX_F32], [64, 1, 1], [64, 1, 1], "T=f32,K=3")
    check("a kernel with a template and two outputs", two.len == 2 && two[0].sum().item() == 2016.0 - 192.0
          && two[1].sum().item() == 2016.0 + 192.0)
    // the shape of the input in the body, and a header
    let hsrc = "uint i = thread_position_in_grid.x;\n    out[i] = twice(a[i]) + float(a_shape[0]);\n"
    let hk = mlx_kernel("with_header", ["a"], ["out"], hsrc, "inline float twice(float v) { return 2.0f * v; }\n")
    let ho = hk.run([ka], [64], MLX_F32, [64, 1, 1], [16, 1, 1], "")
    check("a kernel with a header and a_shape", ho.ok() && ho.sum().item() == 4032.0 + 64.0 * 64.0)
    mlx_clear()
    let broken = mlx_kernel("broken", ["a"], ["out"], "out[0] = undefined_name;\n", "")
    let bo = broken.run([ka], [1], MLX_F32, [1, 1, 1], [1, 1, 1], "")
    check("a kernel that does not compile fails", !bo.ok() || !bo.eval())
    check("its reason", str_len(mlx_error()) > 0)
    mlx_clear()

    // the CPU against the GPU
    let g = m1.matmul(m2).tanh().softmax(1)
    out("gpu", g)
    check("to the CPU", mlx_use_gpu(false) && !mlx_gpu())
    let cpu = m1.matmul(m2).tanh().softmax(1)
    out("cpu", cpu)
    check("back to the GPU", mlx_use_gpu(true) && mlx_gpu())

    // TF32 for the products of matrices, where this MLX has it, and back
    if mlx_fast_f32(true) {
        check("TF32 back off", mlx_fast_f32(false))
        check("f32 again", m1.matmul(m2).sub(m1.matmul(m2)).abs().max().item() == 0.0)
    }
    check("no failure from the choice of TF32", mlx_ok())

    // memory
    check("memory in use", mlx_memory() > 0 && mlx_peak_memory() >= mlx_memory())

    println(format("mlx_test: {g_checks} checks, {g_fails} failed"))
    mut r = g_fails
}
