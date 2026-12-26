// matmul: the product of two matrices of N x N floats on Apple's GPU,
// with lib/mlx.al, its speed, and a check of rows of it against alang on
// the CPU; then with TF32 where the GPU has it (mlx_fast_f32).
//
//   matmul [N] [REPEATS]       (N: 2048, REPEATS: 10)
//
// Built by tools/mlx/build.sh examples/mlx/matmul.al OUT.

import "lib/mlx.al"
import "lib/time.al"

// The whole number of the digits of s (0 when there are none).
fn number(s: string) (n: i64) {
    mut n = 0
    for c in str_bytes(s) {
        if c >= '0' && c <= '9' { mut n = n * 10 + (c - '0') }
    }
}

// a times b, repeats times: the time of one in ms, GFLOP/s, and the
// largest relative error of three rows against the CPU.
fn product(a: MlxArray, b: MlxArray, ad: [f32], bd: [f32], n: i64, repeats: i64) (ms: f64, gflops: f64, worst: f64) {
    // once to warm up (the kernels of Metal are compiled), then timed
    let warm = a.matmul(b)
    let ok = warm.eval()
    warm.free()
    let t0 = time_clock_ns()
    let c = MlxArray { id: 0 }
    for k in 0..repeats {
        mut c = a.matmul(b)
        let done = c.eval()
        if k + 1 < repeats { c.free() }
    }
    let ns = (time_clock_ns() - t0) / repeats
    mut ms = f64(ns) / 1000000.0
    mut gflops = 2.0 * f64(n) * f64(n) * f64(n) / f64(ns)
    let cd = c.values()
    c.free()
    mut worst = 0.0
    for i in [0, n / 3, n - 1] {
        for j in 0..n {
            let sum: f64 = 0.0
            for q in 0..n { mut sum = sum + f64(ad[i * n + q]) * f64(bd[q * n + j]) }
            let d = f64(cd[i * n + j]) - sum
            if d < 0.0 { mut d = -d }
            let m = sum
            if m < 0.0 { mut m = -m }
            if m < 1.0 { mut m = 1.0 }
            if d / m > worst { mut worst = d / m }
        }
    }
    free(cd)
    return
}

fn main(args: [string]) (r: i64) {
    let n: i64 = 2048
    let repeats: i64 = 10
    if args.len > 1 { mut n = number(args[1]) }
    if args.len > 2 { mut repeats = number(args[2]) }
    if n < 1 || repeats < 1 {
        println("usage: matmul [N] [REPEATS]")
        mut r = 2
        return
    }
    if !mlx_gpu() { println("no GPU: MLX runs on the CPU") }
    let device = mlx_device_name()
    println(format("device: {device}; {n} x {n} times {n} x {n}"))

    // the matrices, made here so that the CPU can check the product
    let ad = make([f32], n * n)
    let bd = make([f32], n * n)
    for i in 0..n * n {
        mut ad[i] = f32((i * 7919 % 2003) - 1001) / 1001.0
        mut bd[i] = f32((i * 104729 % 1999) - 999) / 999.0
    }
    let a = mlx_array(ad, [n, n])
    let b = mlx_array(bd, [n, n])

    let (ms, gflops, worst) = product(a, b, ad, bd, n, repeats)
    let ppm = worst * 1000000.0
    println(format("f32:  {ms:.3} ms, {gflops:.1} GFLOP/s; rows 0, n/3 and n-1 against the CPU: largest relative error {ppm:.3} ppm"))
    // TF32, where the GPU has neural accelerators: faster, less exact
    if mlx_fast_f32(true) {
        let (ms2, gflops2, worst2) = product(a, b, ad, bd, n, repeats)
        let ppm2 = worst2 * 1000000.0
        println(format("tf32: {ms2:.3} ms, {gflops2:.1} GFLOP/s; largest relative error {ppm2:.1} ppm"))
        let back = mlx_fast_f32(false)
    }
    if !mlx_ok() {
        println(mlx_error())
        mut r = 1
    } else if worst > 0.001 {
        println("FAIL: the product differs")
        mut r = 1
    } else {
        println("ok")
        mut r = 0
    }
}
