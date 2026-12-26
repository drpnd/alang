// attention: the attention of a transformer, written with the operations
// of lib/mlx.al on Apple's GPU, against the same in alang on the CPU.
//
//   attention [T] [HEADS] [DIM]        (T 256 positions, 8 heads of 64)
//
// For each head: softmax(q k^T / sqrt(DIM) + the causal mask) v, where a
// position sees itself and the ones before it.  Built by
// tools/mlx/build.sh examples/mlx/attention.al OUT.

import "lib/mlx.al"
import "lib/time.al"

fn number(s: string) (n: i64) {
    mut n = 0
    for c in str_bytes(s) {
        if c >= '0' && c <= '9' { mut n = n * 10 + (c - '0') }
    }
}

// e to the power x (x <= 0): e^t * 2^k with t = x - k ln 2 small, and
// e^t by its series.
fn exp(x: f64) (r: f64) {
    if x < -700.0 {
        mut r = 0.0
        return
    }
    let k = i64(x / 0.6931471805599453 - 0.5)
    let t = x - f64(k) * 0.6931471805599453
    mut r = 1.0
    for n in 0..24 { mut r = 1.0 + t * r / f64(24 - n) }
    for z in 0..-k { mut r = r * 0.5 }
}

// The attention of q, k and v ([heads, t, dim]) on the GPU.
fn attention(q: MlxArray, k: MlxArray, v: MlxArray, t: i64, dim: i64) (r: MlxArray) {
    let scores = q.matmul(k.transpose([0, 2, 1])).mul_s(1.0 / sqrt(f64(dim)))
    // position j is hidden from position i when j > i
    let rows = mlx_arange(0.0, f64(t), 1.0).reshape([t, 1])
    let cols = mlx_arange(0.0, f64(t), 1.0).reshape([1, t])
    let masked = mlx_where(cols.gt(rows), mlx_scalar(-1000000000.0), scores)
    mut r = masked.softmax(-1).matmul(v)
}

fn main(args: [string]) (r: i64) {
    let t: i64 = 256
    let heads: i64 = 8
    let dim: i64 = 64
    if args.len > 1 { mut t = number(args[1]) }
    if args.len > 2 { mut heads = number(args[2]) }
    if args.len > 3 { mut dim = number(args[3]) }
    if t < 1 || heads < 1 || dim < 1 {
        println("usage: attention [T] [HEADS] [DIM]")
        mut r = 2
        return
    }
    let q = mlx_random_normal([heads, t, dim], 11)
    let k = mlx_random_normal([heads, t, dim], 12)
    let v = mlx_random_normal([heads, t, dim], 13)

    // the GPU: once to warm up, then timed
    let mark = mlx_mark()
    let ok = attention(q, k, v, t, dim).eval()
    let dropped = mlx_release(mark)
    let t0 = time_clock_ns()
    let out = attention(q, k, v, t, dim)
    let done = out.eval()
    let gpu_us = f64(time_clock_ns() - t0) / 1000.0
    let o = out.values()

    // the CPU, in f64
    let qd = q.values()
    let kd = k.values()
    let vd = v.values()
    let t1 = time_clock_ns()
    let p = make([f64], t)
    let worst: f64 = 0.0
    let scale = 1.0 / sqrt(f64(dim))
    for h in 0..heads {
        let base = h * t * dim
        for i in 0..t {
            let top: f64 = -1.0e300
            for j in 0..i + 1 {
                let s: f64 = 0.0
                for d in 0..dim { mut s = s + f64(qd[base + i * dim + d]) * f64(kd[base + j * dim + d]) }
                mut p[j] = s * scale
                if p[j] > top { mut top = p[j] }
            }
            let total: f64 = 0.0
            for j in 0..i + 1 {
                mut p[j] = exp(p[j] - top)
                mut total = total + p[j]
            }
            for d in 0..dim {
                let acc: f64 = 0.0
                for j in 0..i + 1 { mut acc = acc + p[j] * f64(vd[base + j * dim + d]) }
                let diff = f64(o[base + i * dim + d]) - acc / total
                if diff < 0.0 { mut diff = -diff }
                if diff > worst { mut worst = diff }
            }
        }
    }
    let cpu_ms = f64(time_clock_ns() - t1) / 1000000.0
    println(format("{heads} heads, {t} positions, {dim} dimensions: the GPU in {gpu_us:.0} us, the CPU in {cpu_ms:.1} ms"))
    let ppm = worst * 1000000.0
    println(format("largest difference: {ppm:.2} millionths"))
    if !mlx_ok() {
        println(mlx_error())
        mut r = 1
    } else if worst > 0.0001 {
        println("FAIL: the GPU and the CPU differ")
        mut r = 1
    } else {
        println("ok")
        mut r = 0
    }
}
