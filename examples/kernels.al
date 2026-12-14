// Vector kernels written in alang: the f32 and bf16 kernels of the
// assembler (__vec_dot_f32 and the others) as kernel functions, with the
// same order of operations, so that they give the same bits.  A library:
// import "examples/kernels.al"; examples/kernels_check.al compares every
// one with its builtin.
//
// The sums follow the order of the builtins (dfvm/ASSEMBLY.md, "Vector
// kernels"): 32 partial sums in four f32x8, element i into sum i mod 32;
// then sum j gets sum j + 16, then j + 8 (the two additions below), then
// j + 4, j + 2 and j + 1 (sum); then the elements left, one by one.

// The sum of a[i] * b[i] for i < a.len (__vec_dot_f32).
kernel fn kdot(a: [f32], b: [f32]) (r: f32)
{
    let acc0: f32x8 = 0.0
    let acc1: f32x8 = 0.0
    let acc2: f32x8 = 0.0
    let acc3: f32x8 = 0.0
    let i: i64 = 0
    while i + 32 <= a.len && i + 32 <= b.len {
        mut acc0 = acc0 + load(f32x8, a, i) * load(f32x8, b, i)
        mut acc1 = acc1 + load(f32x8, a, i + 8) * load(f32x8, b, i + 8)
        mut acc2 = acc2 + load(f32x8, a, i + 16) * load(f32x8, b, i + 16)
        mut acc3 = acc3 + load(f32x8, a, i + 24) * load(f32x8, b, i + 24)
        mut i = i + 32
    }
    let s: f32 = sum((acc0 + acc2) + (acc1 + acc3))
    while i < a.len {
        mut s = s + a[i] * b[i]
        mut i = i + 1
    }
    mut r = s
}

// The sum of w[i] * x[i] for bf16 weights w, i < x.len
// (__vec_dot_bf16_f32).
kernel fn kdot_bf16(w: [bf16], x: [f32]) (r: f32)
{
    let acc0: f32x8 = 0.0
    let acc1: f32x8 = 0.0
    let acc2: f32x8 = 0.0
    let acc3: f32x8 = 0.0
    let i: i64 = 0
    while i + 32 <= x.len && i + 32 <= w.len {
        mut acc0 = acc0 + load(f32x8, w, i) * load(f32x8, x, i)
        mut acc1 = acc1 + load(f32x8, w, i + 8) * load(f32x8, x, i + 8)
        mut acc2 = acc2 + load(f32x8, w, i + 16) * load(f32x8, x, i + 16)
        mut acc3 = acc3 + load(f32x8, w, i + 24) * load(f32x8, x, i + 24)
        mut i = i + 32
    }
    let s: f32 = sum((acc0 + acc2) + (acc1 + acc3))
    while i < x.len {
        mut s = s + w[i] * x[i]
        mut i = i + 1
    }
    mut r = s
}

// The sum of a[i] (__vec_sum_f32).
kernel fn ksum(a: [f32]) (r: f32)
{
    let acc0: f32x8 = 0.0
    let acc1: f32x8 = 0.0
    let acc2: f32x8 = 0.0
    let acc3: f32x8 = 0.0
    let i: i64 = 0
    while i + 32 <= a.len {
        mut acc0 = acc0 + load(f32x8, a, i)
        mut acc1 = acc1 + load(f32x8, a, i + 8)
        mut acc2 = acc2 + load(f32x8, a, i + 16)
        mut acc3 = acc3 + load(f32x8, a, i + 24)
        mut i = i + 32
    }
    let s: f32 = sum((acc0 + acc2) + (acc1 + acc3))
    while i < a.len {
        mut s = s + a[i]
        mut i = i + 1
    }
    mut r = s
}

// The sum of a[i] * a[i] (__vec_sumsq_f32).
kernel fn ksumsq(a: [f32]) (r: f32)
{
    let acc0: f32x8 = 0.0
    let acc1: f32x8 = 0.0
    let acc2: f32x8 = 0.0
    let acc3: f32x8 = 0.0
    let i: i64 = 0
    while i + 32 <= a.len {
        let v0: f32x8 = load(f32x8, a, i)
        let v1: f32x8 = load(f32x8, a, i + 8)
        let v2: f32x8 = load(f32x8, a, i + 16)
        let v3: f32x8 = load(f32x8, a, i + 24)
        mut acc0 = acc0 + v0 * v0
        mut acc1 = acc1 + v1 * v1
        mut acc2 = acc2 + v2 * v2
        mut acc3 = acc3 + v3 * v3
        mut i = i + 32
    }
    let s: f32 = sum((acc0 + acc2) + (acc1 + acc3))
    while i < a.len {
        mut s = s + a[i] * a[i]
        mut i = i + 1
    }
    mut r = s
}

// The largest a[i], minus infinity for none (__vec_max_f32).  An element
// replaces the maximum when it is greater: max(e, m) is e > m ? e : m,
// so a NaN never gets in.  The folds take the sum with the higher index
// as the element, as hmax does.
kernel fn kmax(a: [f32]) (r: f32)
{
    // minus infinity: an f32 product that overflows
    let big: f32 = 3.0e38
    let ninf: f32 = 0.0 - big * 10.0
    let m0: f32x8 = ninf
    let m1: f32x8 = ninf
    let m2: f32x8 = ninf
    let m3: f32x8 = ninf
    let i: i64 = 0
    while i + 32 <= a.len {
        mut m0 = max(load(f32x8, a, i), m0)
        mut m1 = max(load(f32x8, a, i + 8), m1)
        mut m2 = max(load(f32x8, a, i + 16), m2)
        mut m3 = max(load(f32x8, a, i + 24), m3)
        mut i = i + 32
    }
    let m: f32 = hmax(max(max(m3, m1), max(m2, m0)))
    while i < a.len {
        // e > m ? e : m on one float
        let e: f32x8 = a[i]
        let mv: f32x8 = m
        mut m = hmax(max(e, mv))
        mut i = i + 1
    }
    mut r = m
}

// o[i] = a[i] + b[i] for i < o.len (__vec_add_f32).
kernel fn kadd(o: [f32], a: [f32], b: [f32]) (r: i64)
{
    let i: i64 = 0
    while i + 8 <= o.len && i + 8 <= a.len && i + 8 <= b.len {
        store(o, i, load(f32x8, a, i) + load(f32x8, b, i))
        mut i = i + 8
    }
    while i < o.len {
        mut o[i] = a[i] + b[i]
        mut i = i + 1
    }
    mut r = 0
}

// o[i] = a[i] * b[i] for i < o.len (__vec_mul_f32).
kernel fn kmul(o: [f32], a: [f32], b: [f32]) (r: i64)
{
    let i: i64 = 0
    while i + 8 <= o.len && i + 8 <= a.len && i + 8 <= b.len {
        store(o, i, load(f32x8, a, i) * load(f32x8, b, i))
        mut i = i + 8
    }
    while i < o.len {
        mut o[i] = a[i] * b[i]
        mut i = i + 1
    }
    mut r = 0
}

// o[i] = a[i] * s for i < o.len (__vec_scale_f32).
kernel fn kscale(o: [f32], a: [f32], s: f32) (r: i64)
{
    let i: i64 = 0
    while i + 8 <= o.len && i + 8 <= a.len {
        store(o, i, load(f32x8, a, i) * s)
        mut i = i + 8
    }
    while i < o.len {
        mut o[i] = a[i] * s
        mut i = i + 1
    }
    mut r = 0
}

// y[i] = y[i] + s * x[i] for i < y.len (__vec_axpy_f32).
kernel fn kaxpy(y: [f32], s: f32, x: [f32]) (r: i64)
{
    let i: i64 = 0
    while i + 8 <= y.len && i + 8 <= x.len {
        store(y, i, load(f32x8, y, i) + s * load(f32x8, x, i))
        mut i = i + 8
    }
    while i < y.len {
        mut y[i] = y[i] + s * x[i]
        mut i = i + 1
    }
    mut r = 0
}

// o[k] = the dot product of row k of w and x, for k < o.len: the rows of
// x.len bf16 weights lie one after the other (__vec_matvec_bf16_f32).
kernel fn kmatvec_bf16(o: [f32], w: [bf16], x: [f32]) (r: i64)
{
    let n: i64 = x.len
    let k: i64 = 0
    while k < o.len {
        let row: [bf16] = w[k * n .. k * n + n]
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

// The q8 matrix w times the q8 vector x, as __vec_matvec_q8 does (see
// "8-bit vectors" in dfvm/ASSEMBLY.md): o[k] for every row k < o.len.  A
// q8 vector of cols values is nb = (cols + 31) / 32 scales (f32), then
// cols signed bytes; the rows of w lie one after the other.  Block j has
// the term f32(S) * (sw * sx), where S is the sum of the products of its
// bytes; the terms of the first 8 * (cols / 256) blocks go to 8 partial
// sums (lane j mod 8), which are folded in halves, and the terms of the
// blocks left are added one by one.
kernel fn kmatvec_q8(o: [f32], w: [i8], x: [i8], cols: i64) (r: i64)
{
    let nb: i64 = 0
    if cols > 0 { mut nb = (cols + 31) / 32 }
    let qs: i64 = 4 * nb + cols
    if cols <= 0 { mut qs = 0 }
    let xs: [f32] = view([f32], x.ptr, nb)
    let xb: [i8] = x[4 * nb .. qs]
    let k: i64 = 0
    while k < o.len {
        let ws: [f32] = view([f32], w.ptr + k * qs, nb)
        let wb: [i8] = w[k * qs + 4 * nb .. k * qs + qs]
        let acc: f32x8 = 0.0
        let p: i64 = 0
        let j: i64 = 0
        while p + 256 <= wb.len && p + 256 <= xb.len && j + 8 <= ws.len && j + 8 <= xs.len {
            let h0: i32x8 = hadd(dot4(load(i8x32, wb, p), load(i8x32, xb, p)), dot4(load(i8x32, wb, p + 32), load(i8x32, xb, p + 32)))
            let h1: i32x8 = hadd(dot4(load(i8x32, wb, p + 64), load(i8x32, xb, p + 64)), dot4(load(i8x32, wb, p + 96), load(i8x32, xb, p + 96)))
            mut h0 = hadd(h0, h1)
            mut h1 = hadd(dot4(load(i8x32, wb, p + 128), load(i8x32, xb, p + 128)), dot4(load(i8x32, wb, p + 160), load(i8x32, xb, p + 160)))
            let h2: i32x8 = hadd(dot4(load(i8x32, wb, p + 192), load(i8x32, xb, p + 192)), dot4(load(i8x32, wb, p + 224), load(i8x32, xb, p + 224)))
            mut h1 = hadd(h1, h2)
            let c: f32x8 = load(f32x8, ws, j) * load(f32x8, xs, j)
            mut acc = acc + f32x8(hadd(h0, h1)) * c
            mut p = p + 256
            mut j = j + 8
        }
        let s: f32 = sum(acc)
        while p + 32 <= wb.len && p + 32 <= xb.len && j < ws.len && j < xs.len {
            let d: f32 = sum(dot4(load(i8x32, wb, p), load(i8x32, xb, p)))
            mut s = s + d * (ws[j] * xs[j])
            mut p = p + 32
            mut j = j + 1
        }
        if j < ws.len && j < xs.len {
            if p < wb.len {
                let e: i64 = 0
                while p < wb.len && p < xb.len {
                    mut e = e + wb[p] * xb[p]
                    mut p = p + 1
                }
                let d: f32 = e
                mut s = s + d * (ws[j] * xs[j])
            }
        }
        mut o[k] = s
        mut k = k + 1
    }
    mut r = 0
}
