// The kernels of the engine on NVIDIA's GPUs (lib/llm/cuda_kernels.cu)
// against the CPU's kernels of the DFVM assembler, bit for bit: weights
// and vectors made 8-bit (q8, q8k), and the products of q8, Q4_K, Q6_K,
// Q4_0 and Q8_0 matrices with them, on random numbers of many shapes
// (columns that are no multiple of 256, or of 32; one token and blocks of
// tokens).  The products of the GPU are those of the CPU to the last bit,
// so that the two engines multiply the same.
//
//   cuda_check       a line for each shape that fails, "ok N" at the end;
//                    status 1 when one failed, 2 when there is no GPU
//
// lib/llm/tests/run.sh builds and runs it where host_has("cuda").

import "lib/cuda.al"
import "lib/buf.al"
import "lib/llm/cuda_kernels.al"

let g_seed: i64 = 88172645463325252
let g_failed: i64 = 0
let g_checks: i64 = 0
let g_args: [i64]

let g_k_q8: i64 = 0
let g_k_wq8: i64 = 0
let g_k_q8k: i64 = 0
let g_k_mm_q8: i64 = 0
let g_k_mm_q8_tc: i64 = 0
let g_k_mm_q40: i64 = 0
let g_k_mm_q4k: i64 = 0
let g_k_mm_q4k_tc: i64 = 0
let g_k_mm_q6k_tc: i64 = 0
let g_k_mm_q6k: i64 = 0
let g_k_q6k_pad: i64 = 0
let g_k_q40_split: i64 = 0
let g_k_q80_split: i64 = 0

// xorshift64: the next random number, 0 .. 2^63 - 1
fn rnd() (r: i64) {
    let x = g_seed
    mut x = x ^ (x << 13)
    mut x = x ^ ((x >> 7) & 144115188075855871)
    mut x = x ^ (x << 17)
    mut g_seed = x
    mut r = x & 9223372036854775807
}

// A random float: mostly in -scale .. scale, now and then 50 times that,
// now and then 0.
fn rnd_f(scale: f64) (r: f64) {
    let k = rnd() % 1000
    let v: f64 = rnd() % 2000001 - 1000000
    mut r = v / 1000000.0 * scale
    if k < 5 {
        mut r = r * 50.0
    } else if k < 10 {
        mut r = 0.0
    }
}

// The bits of a random half float that is a whole multiple of a small
// power of two: normal (exponent 8 .. 19), and now and then below the
// normal ones.
fn rnd_f16() (r: i64) {
    let e = 8 + rnd() % 12
    if rnd() % 16 == 0 {
        mut e = 0
    }
    mut r = (e << 10) | (rnd() % 1024)
}

// The value of the half float of the bits h (no infinities here).
fn f16_value(h: i64) (r: f64) {
    let e = (h >> 10) & 31
    let m: f64 = h & 1023
    if e == 0 {
        mut r = m / 16777216.0
    } else {
        mut r = (1024.0 + m) / 1024.0
        let k = e - 15
        while k > 0 {
            mut r = r * 2.0
            mut k = k - 1
        }
        while k < 0 {
            mut r = r / 2.0
            mut k = k + 1
        }
    }
    if (h & 32768) != 0 {
        mut r = 0.0 - r
    }
}

fn check(ok: bool, what: string) {
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        println(format("FAIL {what}"))
        if !cuda_ok() {
            let e = cuda_error()
            println(format("  {e}"))
        }
    }
}

// The bits of a and b the same.
fn same_bits(a: i64, b: i64, bytes: i64) (yes: bool) {
    mut yes = true
    let i = 0
    while i + 8 <= bytes {
        if __mem_load(a + i) != __mem_load(b + i) {
            mut yes = false
            return
        }
        mut i = i + 8
    }
    while i < bytes {
        if __byte_load(a, i) != __byte_load(b, i) {
            mut yes = false
            return
        }
        mut i = i + 1
    }
}

fn go(k: i64, gx: i64, gy: i64, threads: i64, n: i64) {
    cuda_launch(k, gx, gy, 1, threads, 1, 1, 0, g_args[..n])
}

// rows of cols random floats, scale apart from row to row.
fn rnd_rows(rows: i64, cols: i64) (r: [f32]) {
    mut r = make([f32], rows * cols)
    for i in 0..rows {
        let sc: f64 = 1 + rnd() % 100
        for j in 0..cols {
            mut r[i * cols + j] = rnd_f(sc / 37.0)
        }
    }
}

// q8 matrices and vectors, and their products, for rows x cols and ntok
// tokens.
fn check_q8(rows: i64, cols: i64, ntok: i64) {
    let what = format("q8 {rows} x {cols}, {ntok} tokens")
    let nb = (cols + 31) / 32
    let qs = 4 * nb + cols
    let w = rnd_rows(rows, cols)
    let x = rnd_rows(ntok, cols)
    // the CPU
    let cw = make([u8], rows * qs)
    let cx = make([u8], ntok * qs)
    for i in 0..rows {
        let k = __vec_f32_to_q8(cw.ptr + i * qs, w.ptr + i * cols * 4, cols)
    }
    for t in 0..ntok {
        let k = __vec_f32_to_q8(cx.ptr + t * qs, x.ptr + t * cols * 4, cols)
    }
    let cd = make([f32], ntok * rows)
    for t in 0..ntok {
        let k = __vec_matvec_q8(cd.ptr + t * rows * 4, cw.ptr, cx.ptr + t * qs, rows, cols)
    }
    // the GPU
    let dw = cuda_alloc(rows * cols * 4)
    let dx = cuda_alloc(ntok * cols * 4)
    let wb = cuda_alloc(rows * nb * 32)
    let ws = cuda_alloc(rows * nb * 4)
    let xb = cuda_alloc(ntok * nb * 32)
    let xs = cuda_alloc(ntok * nb * 4)
    let dd = cuda_alloc(ntok * rows * 4)
    cuda_put(dw, w.ptr, rows * cols * 4)
    cuda_put(dx, x.ptr, ntok * cols * 4)
    mut g_args[0] = wb
    mut g_args[1] = ws
    mut g_args[2] = dw
    mut g_args[3] = 2
    mut g_args[4] = cols
    mut g_args[5] = 0
    go(g_k_wq8, (nb + 3) / 4, rows, 128, 6)
    mut g_args[0] = xb
    mut g_args[1] = xs
    mut g_args[2] = dx
    mut g_args[3] = cols
    mut g_args[4] = cols
    go(g_k_q8, (nb + 3) / 4, ntok, 128, 5)
    mut g_args[0] = dd
    mut g_args[1] = wb
    mut g_args[2] = ws
    mut g_args[3] = xb
    mut g_args[4] = xs
    mut g_args[5] = rows
    mut g_args[6] = cols
    mut g_args[7] = ntok
    mut g_args[8] = rows
    go(g_k_mm_q8, (rows + 3) / 4, (ntok + 3) / 4, 128, 9)
    // the weights and the vectors as the CPU has them
    let gb = make([u8], rows * nb * 32)
    let gs = make([f32], rows * nb)
    let ok = cuda_get(gb.ptr, wb, rows * nb * 32)
    mut ok = ok && cuda_get(gs.ptr, ws, rows * nb * 4)
    let fine = ok
    for i in 0..rows {
        if !same_bits(cw.ptr + i * qs, gs.ptr + i * nb * 4, nb * 4) || !same_bits(cw.ptr + i * qs + nb * 4, gb.ptr + i * nb * 32, cols) {
            mut fine = false
        }
    }
    check(fine, format("{what}: the weights"))
    let tb = make([u8], ntok * nb * 32)
    let ts = make([f32], ntok * nb)
    mut ok = cuda_get(tb.ptr, xb, ntok * nb * 32)
    mut ok = ok && cuda_get(ts.ptr, xs, ntok * nb * 4)
    mut fine = ok
    for t in 0..ntok {
        if !same_bits(cx.ptr + t * qs, ts.ptr + t * nb * 4, nb * 4) || !same_bits(cx.ptr + t * qs + nb * 4, tb.ptr + t * nb * 32, cols) {
            mut fine = false
        }
    }
    check(fine, format("{what}: the vectors"))
    let gd = make([f32], ntok * rows)
    mut ok = cuda_get(gd.ptr, dd, ntok * rows * 4)
    check(ok && same_bits(cd.ptr, gd.ptr, ntok * rows * 4), format("{what}: the products"))
    // the same on the tensor cores
    cuda_zero(dd, ntok * rows * 4)
    go(g_k_mm_q8_tc, (rows + 63) / 64, (ntok + 31) / 32, 128, 9)
    mut ok = cuda_get(gd.ptr, dd, ntok * rows * 4)
    check(ok && same_bits(cd.ptr, gd.ptr, ntok * rows * 4), format("{what}: the products on the tensor cores"))
    cuda_free(dw)
    cuda_free(dx)
    cuda_free(wb)
    cuda_free(ws)
    cuda_free(xb)
    cuda_free(xs)
    cuda_free(dd)
    free(w)
    free(x)
    free(cw)
    free(cx)
    free(cd)
    free(gb)
    free(gs)
    free(tb)
    free(ts)
    free(gd)
}

// Random blocks of a GGUF type: the bytes, with half floats that are
// numbers where the type has its d (and dmin).
fn rnd_blocks(kind: i64, count: i64) (r: [u8]) {
    let size = 144
    if kind == 6 {
        mut size = 210
    } else if kind == 40 {
        mut size = 18
    } else if kind == 80 {
        mut size = 34
    }
    mut r = make([u8], count * size)
    for i in 0..count * size {
        mut r[i] = rnd() % 256
    }
    for b in 0..count {
        let at = b * size
        let d = rnd_f16()
        if kind == 6 {
            mut at = b * size + 208
        }
        mut r[at] = d & 255
        mut r[at + 1] = d >> 8
        if kind == 4 {
            let dm = rnd_f16()
            mut r[at + 2] = dm & 255
            mut r[at + 3] = dm >> 8
        }
    }
}

// Q4_K (kind 4) or Q6_K (kind 6) rows times q8k vectors.
fn check_k(kind: i64, rows: i64, cols: i64, ntok: i64) {
    let what = format("Q{kind}_K {rows} x {cols}, {ntok} tokens")
    let nb = cols / 256
    let bs = 144
    if kind == 6 {
        mut bs = 210
    }
    let w = rnd_blocks(kind, rows * nb)
    let x = rnd_rows(ntok, cols)
    let cx = make([u8], ntok * nb * 304)
    for t in 0..ntok {
        let k = __vec_f32_to_q8k(cx.ptr + t * nb * 304, x.ptr + t * cols * 4, cols)
    }
    let cd = make([f32], ntok * rows)
    for t in 0..ntok {
        if kind == 4 {
            let k = __vec_matvec_q4k(cd.ptr + t * rows * 4, w.ptr, cx.ptr + t * nb * 304, rows, cols)
        } else {
            let k = __vec_matvec_q6k(cd.ptr + t * rows * 4, w.ptr, cx.ptr + t * nb * 304, rows, cols)
        }
    }
    let dw = cuda_alloc(rows * nb * bs)
    let dk = cuda_alloc(rows * nb * 224)
    let dx = cuda_alloc(ntok * cols * 4)
    let xk = cuda_alloc(ntok * nb * 304)
    let dd = cuda_alloc(ntok * rows * 4)
    cuda_put(dw, w.ptr, rows * nb * bs)
    cuda_put(dx, x.ptr, ntok * cols * 4)
    let mw = dw
    if kind == 6 {
        mut g_args[0] = dk
        mut g_args[1] = dw
        mut g_args[2] = rows * nb
        go(g_k_q6k_pad, (rows * nb + 8) / 9, 1, 126, 3)
        mut mw = dk
    }
    mut g_args[0] = xk
    mut g_args[1] = dx
    mut g_args[2] = cols
    mut g_args[3] = cols
    go(g_k_q8k, (nb + 3) / 4, ntok, 128, 4)
    mut g_args[0] = dd
    mut g_args[1] = mw
    mut g_args[2] = xk
    mut g_args[3] = rows
    mut g_args[4] = cols
    mut g_args[5] = ntok
    mut g_args[6] = rows
    if kind == 4 {
        go(g_k_mm_q4k, (rows + 3) / 4, (ntok + 3) / 4, 128, 7)
    } else {
        go(g_k_mm_q6k, (rows + 3) / 4, (ntok + 3) / 4, 128, 7)
    }
    let gx = make([u8], ntok * nb * 304)
    let ok = cuda_get(gx.ptr, xk, ntok * nb * 304)
    check(ok && same_bits(cx.ptr, gx.ptr, ntok * nb * 304), format("{what}: the q8k vectors"))
    let gd = make([f32], ntok * rows)
    mut ok = cuda_get(gd.ptr, dd, ntok * rows * 4)
    check(ok && same_bits(cd.ptr, gd.ptr, ntok * rows * 4), format("{what}: the products"))
    // the same on the tensor cores
    cuda_zero(dd, ntok * rows * 4)
    if kind == 4 {
        go(g_k_mm_q4k_tc, (rows + 63) / 64, (ntok + 31) / 32, 128, 7)
    } else {
        go(g_k_mm_q6k_tc, (rows + 63) / 64, (ntok + 31) / 32, 128, 7)
    }
    mut ok = cuda_get(gd.ptr, dd, ntok * rows * 4)
    check(ok && same_bits(cd.ptr, gd.ptr, ntok * rows * 4), format("{what}: the products on the tensor cores"))
    cuda_free(dw)
    cuda_free(dk)
    cuda_free(dx)
    cuda_free(xk)
    cuda_free(dd)
    free(w)
    free(x)
    free(cx)
    free(cd)
    free(gx)
    free(gd)
}

// Q4_0 (kind 40) rows times q8 vectors, and Q8_0 (kind 80) rows as the
// CPU engine's q8 copy of them times q8 vectors.
fn check_0(kind: i64, rows: i64, cols: i64, ntok: i64) {
    let what = format("Q4_0 {rows} x {cols}, {ntok} tokens")
    if kind == 80 {
        mut what = format("Q8_0 {rows} x {cols}, {ntok} tokens")
    }
    let nb = cols / 32
    let qs = 4 * nb + cols
    let bs = 18
    if kind == 80 {
        mut bs = 34
    }
    let w = rnd_blocks(kind, rows * nb)
    let x = rnd_rows(ntok, cols)
    let cx = make([u8], ntok * qs)
    for t in 0..ntok {
        let k = __vec_f32_to_q8(cx.ptr + t * qs, x.ptr + t * cols * 4, cols)
    }
    let cd = make([f32], ntok * rows)
    // the CPU: Q4_0 by its kernel; Q8_0 as the q8 copy of team.al
    let cw = make([u8], rows * qs)
    if kind == 80 {
        for i in 0..rows {
            let sv = view([f32], cw.ptr + i * qs, nb)
            for j in 0..nb {
                let b = (i * nb + j) * 34
                mut sv[j] = f16_value(w[b] | (w[b + 1] << 8))
                for c in 0..32 {
                    __byte_store(cw.ptr + i * qs + nb * 4 + j * 32, c, w[b + 2 + c])
                }
            }
        }
    }
    for t in 0..ntok {
        if kind == 40 {
            let k = __vec_matvec_q4_0(cd.ptr + t * rows * 4, w.ptr, cx.ptr + t * qs, rows, cols)
        } else {
            let k = __vec_matvec_q8(cd.ptr + t * rows * 4, cw.ptr, cx.ptr + t * qs, rows, cols)
        }
    }
    let dw = cuda_alloc(rows * nb * bs)
    let wb = cuda_alloc(rows * nb * 32)
    let ws = cuda_alloc(rows * nb * 4)
    let dx = cuda_alloc(ntok * cols * 4)
    let xb = cuda_alloc(ntok * nb * 32)
    let xs = cuda_alloc(ntok * nb * 4)
    let dd = cuda_alloc(ntok * rows * 4)
    cuda_put(dw, w.ptr, rows * nb * bs)
    cuda_put(dx, x.ptr, ntok * cols * 4)
    mut g_args[0] = wb
    mut g_args[1] = ws
    mut g_args[2] = dw
    mut g_args[3] = rows * nb
    if kind == 40 {
        go(g_k_q40_split, (rows * nb + 255) / 256, 1, 256, 4)
    } else {
        mut g_args[4] = 0
        go(g_k_q80_split, (rows * nb + 255) / 256, 1, 256, 5)
    }
    mut g_args[0] = xb
    mut g_args[1] = xs
    mut g_args[2] = dx
    mut g_args[3] = cols
    mut g_args[4] = cols
    go(g_k_q8, (nb + 3) / 4, ntok, 128, 5)
    mut g_args[0] = dd
    mut g_args[1] = wb
    mut g_args[2] = ws
    mut g_args[3] = xb
    mut g_args[4] = xs
    mut g_args[5] = rows
    mut g_args[6] = cols
    mut g_args[7] = ntok
    mut g_args[8] = rows
    if kind == 40 {
        go(g_k_mm_q40, (rows + 3) / 4, (ntok + 3) / 4, 128, 9)
    } else {
        go(g_k_mm_q8, (rows + 3) / 4, (ntok + 3) / 4, 128, 9)
    }
    let gd = make([f32], ntok * rows)
    let ok = cuda_get(gd.ptr, dd, ntok * rows * 4)
    check(ok && same_bits(cd.ptr, gd.ptr, ntok * rows * 4), format("{what}: the products"))
    cuda_free(dw)
    cuda_free(wb)
    cuda_free(ws)
    cuda_free(dx)
    cuda_free(xb)
    cuda_free(xs)
    cuda_free(dd)
    free(w)
    free(x)
    free(cx)
    free(cd)
    free(cw)
    free(gd)
}

// cuda_check --bench: the time of the products of a token with q8
// matrices of the sizes of models, and their bytes a second.
fn bench() {
    let shapes = [2048, 2560, 10240, 2560, 2560, 10240, 262144, 2560, 5120, 5120, 25600, 5120]
    let i = 0
    while i < shapes.len {
        let rows = shapes[i]
        let cols = shapes[i + 1]
        let nb = (cols + 31) / 32
        let wb = cuda_alloc(rows * nb * 32)
        let ws = cuda_alloc(rows * nb * 4)
        let xb = cuda_alloc(nb * 32)
        let xs = cuda_alloc(nb * 4)
        let dd = cuda_alloc(rows * 4)
        cuda_zero(wb, rows * nb * 32)
        cuda_zero(ws, rows * nb * 4)
        cuda_zero(xb, nb * 32)
        cuda_zero(xs, nb * 4)
        mut g_args[0] = dd
        mut g_args[1] = wb
        mut g_args[2] = ws
        mut g_args[3] = xb
        mut g_args[4] = xs
        mut g_args[5] = rows
        mut g_args[6] = cols
        mut g_args[7] = 1
        mut g_args[8] = rows
        go(g_k_mm_q8, (rows + 3) / 4, 1, 128, 9)
        cuda_mark(0)
        for k in 0..100 {
            go(g_k_mm_q8, (rows + 3) / 4, 1, 128, 9)
        }
        cuda_mark(1)
        let ns = cuda_elapsed(0, 1) / 100
        let gbs = rows * nb * 36 / ns
        println(format("q8 {rows} x {cols}, a token: {ns} ns, {gbs} GB/s"))
        // 512 tokens, by warps of 4 tokens and on the tensor cores
        let nt = 512
        let xb2 = cuda_alloc(nt * nb * 32)
        let xs2 = cuda_alloc(nt * nb * 4)
        let dd2 = cuda_alloc(nt * rows * 4)
        cuda_zero(xb2, nt * nb * 32)
        cuda_zero(xs2, nt * nb * 4)
        mut g_args[0] = dd2
        mut g_args[3] = xb2
        mut g_args[4] = xs2
        mut g_args[7] = nt
        cuda_mark(0)
        go(g_k_mm_q8, (rows + 3) / 4, nt / 4, 128, 9)
        cuda_mark(1)
        go(g_k_mm_q8_tc, (rows + 63) / 64, nt / 32, 128, 9)
        cuda_mark(2)
        let n1 = cuda_elapsed(0, 1)
        let n2 = cuda_elapsed(1, 2)
        let g1 = rows * cols / 1000 * nt / n1
        let g2 = rows * cols / 1000 * nt / n2
        println(format("  512 tokens: {n1} ns ({g1} T MAC/s); on the tensor cores {n2} ns ({g2} T MAC/s)"))
        cuda_free(xb2)
        cuda_free(xs2)
        cuda_free(dd2)
        cuda_free(wb)
        cuda_free(ws)
        cuda_free(xb)
        cuda_free(xs)
        cuda_free(dd)
        mut i = i + 2
    }
    // Q4_K and Q6_K rows (zero blocks) times a q8k vector
    let kshapes = [6656, 6656, 17920, 6656, 6656, 17920, 202048, 6656]
    mut i = 0
    while i < kshapes.len {
        let rows = kshapes[i]
        let cols = kshapes[i + 1]
        let nb = cols / 256
        for kind in [4, 6] {
            let bs = 144
            if kind == 6 {
                mut bs = 224
            }
            let w = cuda_alloc(rows * nb * bs)
            let xk = cuda_alloc(nb * 304)
            let dd = cuda_alloc(rows * 4)
            cuda_zero(w, rows * nb * bs)
            cuda_zero(xk, nb * 304)
            mut g_args[0] = dd
            mut g_args[1] = w
            mut g_args[2] = xk
            mut g_args[3] = rows
            mut g_args[4] = cols
            mut g_args[5] = 1
            mut g_args[6] = rows
            let k = g_k_mm_q4k
            if kind == 6 {
                mut k = g_k_mm_q6k
            }
            go(k, (rows + 3) / 4, 1, 128, 7)
            cuda_mark(0)
            for r in 0..20 {
                go(k, (rows + 3) / 4, 1, 128, 7)
            }
            cuda_mark(1)
            let ns = cuda_elapsed(0, 1) / 20
            let bytes = rows * nb * 144
            if kind == 6 {
                mut bytes = rows * nb * 210
            }
            let gbs = bytes / ns
            println(format("Q{kind}_K {rows} x {cols}, a token: {ns} ns, {gbs} GB/s of the file's blocks"))
            // 512 tokens, by warps of 4 tokens and on the tensor cores
            let nt = 512
            let xk2 = cuda_alloc(nt * nb * 304)
            let dd2 = cuda_alloc(nt * rows * 4)
            cuda_zero(xk2, nt * nb * 304)
            mut g_args[0] = dd2
            mut g_args[2] = xk2
            mut g_args[5] = nt
            let ktc = g_k_mm_q4k_tc
            if kind == 6 {
                mut ktc = g_k_mm_q6k_tc
            }
            cuda_mark(0)
            go(k, (rows + 3) / 4, nt / 4, 128, 7)
            cuda_mark(1)
            go(ktc, (rows + 63) / 64, nt / 32, 128, 7)
            cuda_mark(2)
            let n1 = cuda_elapsed(0, 1)
            let n2 = cuda_elapsed(1, 2)
            let g1 = rows * cols / 1000 * nt / n1
            let g2 = rows * cols / 1000 * nt / n2
            println(format("  512 tokens: {n1} ns ({g1} T MAC/s); on the tensor cores {n2} ns ({g2} T MAC/s)"))
            cuda_free(xk2)
            cuda_free(dd2)
            cuda_free(w)
            cuda_free(xk)
            cuda_free(dd)
        }
        mut i = i + 2
    }
}

fn main() (r: i64) {
    mut r = 0
    if !cuda_open() {
        let e = cuda_error()
        println(format("no GPU: {e}"))
        mut r = 2
        return
    }
    mut g_args = make([i64], 16)
    let b = make(Buf)
    let k = cuda_kernels_ptx(b)
    let m = cuda_module_bytes(buf_view(b))
    mut g_k_q8 = cuda_kernel(m, "k_q8")
    mut g_k_wq8 = cuda_kernel(m, "k_wq8")
    mut g_k_q8k = cuda_kernel(m, "k_q8k")
    mut g_k_mm_q8 = cuda_kernel(m, "k_mm_q8")
    mut g_k_mm_q8_tc = cuda_kernel(m, "k_mm_q8_tc")
    mut g_k_mm_q40 = cuda_kernel(m, "k_mm_q40")
    mut g_k_mm_q4k = cuda_kernel(m, "k_mm_q4k")
    mut g_k_mm_q4k_tc = cuda_kernel(m, "k_mm_q4k_tc")
    mut g_k_mm_q6k_tc = cuda_kernel(m, "k_mm_q6k_tc")
    mut g_k_mm_q6k = cuda_kernel(m, "k_mm_q6k")
    mut g_k_q6k_pad = cuda_kernel(m, "k_q6k_pad")
    mut g_k_q40_split = cuda_kernel(m, "k_q40_split")
    mut g_k_q80_split = cuda_kernel(m, "k_q80_split")
    check(cuda_ok(), "the kernels")
    if !cuda_ok() {
        mut r = 1
        return
    }
    let args: [string] = os_args()
    if args.len > 1 && __str_eq(args[1], "--bench") != 0 {
        bench()
        return
    }
    // columns: below a block, a block, not a multiple of 32, of 256, and
    // the sizes of models; tokens: one, a few, more than a group of 4
    let shapes = [1, 32, 1, 3, 64, 2, 5, 96, 1, 7, 200, 3, 33, 256, 5, 11, 288, 1, 6, 1000, 2, 64, 2560, 1, 17, 2560, 6, 9, 4128, 3, 130, 5120, 1, 4, 10240, 9,
                  70, 2560, 33, 129, 1000, 64, 65, 2304, 17, 200, 5376, 50]
    let i = 0
    while i < shapes.len {
        check_q8(shapes[i], shapes[i + 1], shapes[i + 2])
        mut i = i + 3
    }
    let kshapes = [3, 256, 1, 7, 512, 3, 64, 2560, 1, 9, 1280, 5, 130, 5120, 1, 4, 5376, 6, 33, 1536, 9,
                   70, 2560, 33, 129, 1536, 64, 65, 6656, 17]
    mut i = 0
    while i < kshapes.len {
        check_k(4, kshapes[i], kshapes[i + 1], kshapes[i + 2])
        check_k(6, kshapes[i], kshapes[i + 1], kshapes[i + 2])
        mut i = i + 3
    }
    let zshapes = [3, 32, 1, 5, 64, 3, 7, 288, 2, 64, 2560, 1, 9, 2560, 5, 33, 5120, 7]
    mut i = 0
    while i < zshapes.len {
        check_0(40, zshapes[i], zshapes[i + 1], zshapes[i + 2])
        check_0(80, zshapes[i], zshapes[i + 1], zshapes[i + 2])
        mut i = i + 3
    }
    cuda_close()
    if g_failed > 0 {
        println(format("{g_failed} of {g_checks} checks failed"))
        mut r = 1
    } else {
        println(format("ok {g_checks}"))
    }
}
