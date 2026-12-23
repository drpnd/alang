// The LLM library (lib/llm): the kernel functions of the engine that
// lib/kernels.al does not have.

// The f32 matrix w (rows of x.len, one after the other) times x: o[k]
// for every row k < o.len, summed in the order of kmatvec_bf16
// (lib/kernels.al).
kernel fn kmatvec_f32(o: [f32], w: [f32], x: [f32]) (r: i64)
{
    let n: i64 = x.len
    let k: i64 = 0
    while k < o.len {
        let row: [f32] = w[k * n .. k * n + n]
        let acc0: f32x8 = 0.0
        let acc1: f32x8 = 0.0
        let acc2: f32x8 = 0.0
        let acc3: f32x8 = 0.0
        let i: i64 = 0
        while i + 32 <= row.len && i + 32 <= x.len {
            mut acc0 = acc0 + load(f32x8, row, i) * load(f32x8, x, i)
            mut acc1 = acc1 + load(f32x8, row, i + 8) * load(f32x8, x, i + 8)
            mut acc2 = acc2 + load(f32x8, row, i + 16) * load(f32x8, x, i + 16)
            mut acc3 = acc3 + load(f32x8, row, i + 24) * load(f32x8, x, i + 24)
            mut i = i + 32
        }
        let s: f32 = sum((acc0 + acc2) + (acc1 + acc3))
        while i < n {
            mut s = s + row[i] * x[i]
            mut i = i + 1
        }
        mut o[k] = s
        mut k = k + 1
    }
    mut r = 0
}

// g = g / (1 + e), element by element: with e = exp(-g) this is silu(g),
// g * sigmoid(g).
kernel fn ksilu(g: [f32], e: [f32]) (r: i64)
{
    let one: f32x8 = 1.0
    let i: i64 = 0
    while i + 8 <= g.len && i + 8 <= e.len {
        store(g, i, load(f32x8, g, i) / (load(f32x8, e, i) + one))
        mut i = i + 8
    }
    while i < g.len {
        mut g[i] = g[i] / (e[i] + 1.0)
        mut i = i + 1
    }
    mut r = 0
}
