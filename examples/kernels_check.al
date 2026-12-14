// Every kernel of examples/kernels.al against its builtin, for lengths
// around the blocks of 8 and 32 elements: the same bits, or a line that
// names the kernel and the length (and the exit status counts them).
import "examples/kernels.al"

let CELL: i64 = 0
let SEED: i64 = 12345

// The bits of the f32 nearest x.
fn fbits(x: f64) (r: i64)
{
    if CELL == 0 {
        mut CELL = __os_alloc(8)
    }
    let c: [f32] = view([f32], CELL, 1)
    mut c[0] = x
    mut r = view([u32], CELL, 1)[0]
}

// A float from -2 to 2 in steps of 1/1024, now and then 0 or -0.
fn rnd() (r: f64)
{
    mut SEED = SEED * 6364136223846793005 + 1442695040888963407
    let k: i64 = (SEED >> 33) & 4095
    mut r = (k - 2048) * 0.0009765625
    if (SEED & 255) < 8 { mut r = 0.0 }
    if (SEED & 255) == 9 { mut r = 0.0 * (0.0 - 1.0) }
}

// The number of i < n where the floats of a and b have other bits.
fn ndiff(a: [f32], b: [f32], n: i64) (r: i64)
{
    let ua: [u32] = view([u32], a.ptr, n)
    let ub: [u32] = view([u32], b.ptr, n)
    let i: i64 = 0
    mut r = 0
    while i < n {
        if ua[i] != ub[i] { mut r = r + 1 }
        mut i = i + 1
    }
}

fn check(name: str, n: i64, bad: i64) (r: i64)
{
    if bad != 0 {
        __print_str_ln(__str_cat(name, __str_cat(" differs for n = ", __str_fmt_int(n))))
    }
    mut r = bad
}

// The maximum of 0 and -0 in every two places of 40 floats (the others
// -1): the first of two equal floats stays, as in the builtin.
fn check_max_zeros() (r: i64)
{
    let a: [f32] = make([f32], 40)
    let neg0: f64 = 0.0 * (0.0 - 1.0)
    let p: i64 = 0
    let q: i64 = 0
    let i: i64 = 0
    mut r = 0
    while p < 40 {
        mut q = 0
        while q < 40 {
            if p != q {
                mut i = 0
                while i < 40 {
                    mut a[i] = 0.0 - 1.0
                    mut i = i + 1
                }
                mut a[p] = neg0
                mut a[q] = 0.0
                let n: i64 = 32
                while n <= 40 {
                    let d: f32 = __vec_max_f32(a.ptr, n)
                    if fbits(kmax(a[0..n])) != fbits(d) { mut r = r + 1 }
                    mut n = n + 8
                }
            }
            mut q = q + 1
        }
        mut p = p + 1
    }
    mut r = check("max of zeros", 40, r)
}

// The q8 matrix of 5 rows times a q8 vector, for cols values: random
// scales and random bytes (also -128), against __vec_matvec_q8; and
// times 3 vectors (kmatmul_q8) against __vec_matvec_q8 for each.
fn check_q8(cols: i64) (r: i64)
{
    let rows: i64 = 5
    let nt: i64 = 3
    let nb: i64 = (cols + 31) / 32
    let qs: i64 = 4 * nb + cols
    let xs: i64 = qs + 4
    let w: [i8] = make([i8], rows * qs + 1)
    let x: [i8] = make([i8], nt * xs + 1)
    let o1: [f32] = make([f32], nt * (rows + 2))
    let o2: [f32] = make([f32], nt * (rows + 2))
    let i: i64 = 0
    let k: i64 = 0
    while k < rows + nt {
        let q: [i8] = x[0..qs]
        if k < rows {
            mut q = w[k * qs .. k * qs + qs]
        } else {
            mut q = x[(k - rows) * xs .. (k - rows) * xs + qs]
        }
        let sc: [f32] = view([f32], q.ptr, nb)
        mut i = 0
        while i < nb {
            mut sc[i] = rnd() * 0.01
            mut i = i + 1
        }
        mut i = 4 * nb
        while i < qs {
            mut SEED = SEED * 6364136223846793005 + 1442695040888963407
            mut q[i] = ((SEED >> 33) & 255) - 128
            mut i = i + 1
        }
        mut k = k + 1
    }
    let z: i64 = 0
    mut z = __vec_matvec_q8(o1.ptr, w.ptr, x.ptr, rows, cols)
    mut z = kmatvec_q8(o2[0..rows], w[0 .. rows * qs], x[0..qs], cols)
    mut r = check("matvec_q8", cols, ndiff(o1, o2, rows))
    let b: i64 = 0
    while b < nt {
        mut z = __vec_matvec_q8(o1.ptr + b * (rows + 2) * 4, w.ptr, x.ptr + b * xs, rows, cols)
        mut b = b + 1
    }
    mut z = kmatmul_q8(o2, rows + 2, w[0 .. rows * qs], x, xs, nt, cols)
    mut r = r + check("matmul_q8", cols, ndiff(o1, o2, nt * (rows + 2)))
}

// The bf16 matrix w of 3 rows of n times the 2 vectors of x (at x[0] and
// x[n + 3]), against __vec_matvec_bf16_f32 for each.
fn check_mm_bf16(w: [bf16], x: [f32], n: i64) (r: i64)
{
    let o1: [f32] = make([f32], 10)
    let o2: [f32] = make([f32], 10)
    let z: i64 = __vec_matvec_bf16_f32(o1.ptr, w.ptr, x.ptr, 3, n)
    mut z = __vec_matvec_bf16_f32(o1.ptr + 5 * 4, w.ptr, x.ptr + (n + 3) * 4, 3, n)
    mut z = kmatmul_bf16(o2, 5, w[0 .. 3 * n], x, n + 3, 2, n)
    mut r = check("matmul_bf16", n, ndiff(o1, o2, 10))
}

fn main() (r: i64)
{
    let sizes: [i64] = make([i64], 12)
    mut sizes[0] = 0
    mut sizes[1] = 1
    mut sizes[2] = 7
    mut sizes[3] = 8
    mut sizes[4] = 9
    mut sizes[5] = 31
    mut sizes[6] = 32
    mut sizes[7] = 33
    mut sizes[8] = 63
    mut sizes[9] = 100
    mut sizes[10] = 1000
    mut sizes[11] = 1536
    let bad: i64 = 0
    let si: i64 = 0
    while si < sizes.len {
        let n: i64 = sizes[si]
        let ab: [f32] = make([f32], 2 * n + 6)
        let a: [f32] = ab[0 .. n + 1]
        let b: [f32] = ab[n + 3 .. 2 * n + 4]
        let w: [bf16] = make([bf16], 3 * n + 1)
        let o1: [f32] = make([f32], n + 4)
        let o2: [f32] = make([f32], n + 4)
        let i: i64 = 0
        while i < n {
            mut a[i] = rnd()
            mut b[i] = rnd()
            mut i = i + 1
        }
        mut i = 0
        while i < 3 * n {
            mut w[i] = rnd()
            mut i = i + 1
        }
        let an: [f32] = a[0..n]
        let bn: [f32] = b[0..n]
        let z: i64 = 0
        let d: f32 = 0.0
        mut d = __vec_dot_f32(a.ptr, b.ptr, n)
        mut bad = bad + check("dot", n, fbits(kdot(an, bn)) != fbits(d))
        mut d = __vec_dot_bf16_f32(w.ptr, a.ptr, n)
        mut bad = bad + check("dot_bf16", n, fbits(kdot_bf16(w[0..n], an)) != fbits(d))
        mut d = __vec_sum_f32(a.ptr, n)
        mut bad = bad + check("sum", n, fbits(ksum(an)) != fbits(d))
        mut d = __vec_sumsq_f32(a.ptr, n)
        mut bad = bad + check("sumsq", n, fbits(ksumsq(an)) != fbits(d))
        mut d = __vec_max_f32(a.ptr, n)
        mut bad = bad + check("max", n, fbits(kmax(an)) != fbits(d))
        mut z = __vec_add_f32(o1.ptr, a.ptr, b.ptr, n)
        mut z = kadd(o2[0..n], an, bn)
        mut bad = bad + check("add", n, ndiff(o1, o2, n))
        mut z = __vec_mul_f32(o1.ptr, a.ptr, b.ptr, n)
        mut z = kmul(o2[0..n], an, bn)
        mut bad = bad + check("mul", n, ndiff(o1, o2, n))
        mut z = __vec_scale_f32(o1.ptr, a.ptr, 0.7, n)
        mut z = kscale(o2[0..n], an, 0.7)
        mut bad = bad + check("scale", n, ndiff(o1, o2, n))
        mut i = 0
        while i < n {
            mut o1[i] = b[i]
            mut o2[i] = b[i]
            mut i = i + 1
        }
        mut z = __vec_axpy_f32(o1.ptr, 1.3, a.ptr, n)
        mut z = kaxpy(o2[0..n], 1.3, an)
        mut bad = bad + check("axpy", n, ndiff(o1, o2, n))
        // a matrix of 3 rows of n
        mut z = __vec_matvec_bf16_f32(o1.ptr, w.ptr, a.ptr, 3, n)
        mut z = kmatvec_bf16(o2[0..3], w, an)
        mut bad = bad + check("matvec_bf16", n, ndiff(o1, o2, 3))
        mut bad = bad + check_mm_bf16(w, ab, n)
        mut si = si + 1
    }
    mut bad = bad + check_max_zeros()
    let cs: [i64] = make([i64], 14)
    mut cs[0] = 0
    mut cs[1] = 1
    mut cs[2] = 31
    mut cs[3] = 32
    mut cs[4] = 33
    mut cs[5] = 255
    mut cs[6] = 256
    mut cs[7] = 257
    mut cs[8] = 300
    mut cs[9] = 511
    mut cs[10] = 512
    mut cs[11] = 1000
    mut cs[12] = 1536
    mut cs[13] = 2304
    mut si = 0
    while si < cs.len {
        mut bad = bad + check_q8(cs[si])
        mut si = si + 1
    }
    if bad == 0 {
        println("every kernel gives the bits of its builtin")
    }
    mut r = bad
}
