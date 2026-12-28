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

// One token through the state of a head of linear attention (the gated
// delta rule, linear.al).  s holds v.len rows of k.len floats: row j is
// what the head's value j is along the keys.  Every row first fades,
// times gb[0]; then it learns its value for this key: by d = (v[j] - row
// . k) * gb[1], row = row + d k; and o[j] = row . q.
kernel fn kdelta(s: [f32], q: [f32], k: [f32], v: [f32], o: [f32], gb: [f32]) (r: i64)
{
    let n: i64 = k.len
    let fade: f32 = gb[0]
    let beta: f32 = gb[1]
    let f8: f32x8 = f32x8(fade)
    let j: i64 = 0
    while j < o.len && j < v.len {
        let row: [f32] = s[j * n .. j * n + n]
        let a0: f32x8 = 0.0
        let a1: f32x8 = 0.0
        let i: i64 = 0
        while i + 16 <= row.len && i + 16 <= k.len {
            let w0: f32x8 = load(f32x8, row, i) * f8
            let w1: f32x8 = load(f32x8, row, i + 8) * f8
            store(row, i, w0)
            store(row, i + 8, w1)
            mut a0 = a0 + w0 * load(f32x8, k, i)
            mut a1 = a1 + w1 * load(f32x8, k, i + 8)
            mut i = i + 16
        }
        let m: f32 = sum(a0 + a1)
        while i < row.len && i < k.len {
            mut row[i] = row[i] * fade
            mut m = m + row[i] * k[i]
            mut i = i + 1
        }
        let d: f32 = (v[j] - m) * beta
        let d8: f32x8 = f32x8(d)
        let c0: f32x8 = 0.0
        let c1: f32x8 = 0.0
        mut i = 0
        while i + 16 <= row.len && i + 16 <= k.len && i + 16 <= q.len {
            let u0: f32x8 = load(f32x8, row, i) + d8 * load(f32x8, k, i)
            let u1: f32x8 = load(f32x8, row, i + 8) + d8 * load(f32x8, k, i + 8)
            store(row, i, u0)
            store(row, i + 8, u1)
            mut c0 = c0 + u0 * load(f32x8, q, i)
            mut c1 = c1 + u1 * load(f32x8, q, i + 8)
            mut i = i + 16
        }
        let y: f32 = sum(c0 + c1)
        while i < row.len && i < k.len && i < q.len {
            mut row[i] = row[i] + d * k[i]
            mut y = y + row[i] * q[i]
            mut i = i + 1
        }
        mut o[j] = y
        mut j = j + 1
    }
    mut r = 0
}

// The words s into d, the first first: the bits of numbers of any type
// (a cache of bf16 or f32 moved or copied, cache.al).  d may start below
// s in the same memory.
kernel fn kcopy32(d: [u32], s: [u32]) (r: i64)
{
    let i: i64 = 0
    while i + 8 <= d.len && i + 8 <= s.len {
        store(d, i, load(i32x8, s, i))
        mut i = i + 8
    }
    while i < d.len && i < s.len {
        mut d[i] = s[i]
        mut i = i + 1
    }
    mut r = i
}

// y = y + s[p] v[p] for every row p of v (rows of y.len bf16, one after
// the other), the rows in order and every element rounded as v_axpy
// rounds: the values of a cache of bf16 times the weights of the
// attention (attn.al).
kernel fn kmix_bf16(y: [f32], s: [f32], v: [bf16]) (r: i64)
{
    let n: i64 = y.len
    let p: i64 = 0
    while p < s.len {
        let row: [bf16] = v[p * n .. p * n + n]
        let w: f32x8 = f32x8(s[p])
        let i: i64 = 0
        while i + 16 <= row.len && i + 16 <= y.len {
            store(y, i, load(f32x8, y, i) + w * load(f32x8, row, i))
            store(y, i + 8, load(f32x8, y, i + 8) + w * load(f32x8, row, i + 8))
            mut i = i + 16
        }
        let ws: f32 = s[p]
        while i < row.len && i < y.len {
            mut y[i] = y[i] + ws * row[i]
            mut i = i + 1
        }
        mut p = p + 1
    }
    mut r = 0
}
