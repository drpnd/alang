// Runs the vector kernels on the cases of selfhost/tests/vec_check.py and
// writes what they return to a file, which vec_check.py compares bit for
// bit with selfhost/tests/vec_reference.py.
//
//   vec_kernels DATA CASES OUT
//
// DATA   n floats of 4 bytes (a), n floats of 4 bytes (b), n bf16 values
//        of 2 bytes (w)
// CASES  four words of 8 bytes: n, the number of cases, the size of OUT,
//        0; then five words for every case: the kernel (1 to 25), the
//        first element, the number of elements (of rows for 18 and 21),
//        the bits of a double for the kernels that take one float (the
//        number of columns for 18 and 21), and 1 when the destination is
//        also the first source (2: the source is b; for 21, 0: the rows
//        of w and the vector b made q8 by kernels 20 and 19, 1: the bytes
//        from w and from a taken as q8 data); 22: the q8k vector of a; 23:
//        the bytes of w as rows of Q4_K blocks times b made q8k; 24: of
//        Q6_K blocks the same; 25: of Q4_0 blocks times b made q8
// OUT    for a kernel with a result its 8 bytes; for the others the
//        destination with 8 guard words of 4 bytes on each side (for 19
//        and 20 the q8 vector, 4 nb + n bytes, in whole words)
//
// The exit status is 0 when everything ran, and 2 to 5 otherwise.

// Eight bytes of memory for bits_to_float.
let CELL: i64 = 0

// Memory for the q8 matrix and vector of kernel 21.
let Q8MEM: i64 = 0

// The bytes of a q8 vector of n values.
fn q8_size(n: i64) (r: i64)
{
    mut r = 0
    if n > 0 {
        mut r = (n + 31) / 32 * 4 + n
    }
}

// The bits x taken as a float (a call converts a whole number given for
// a float parameter, so the bits go through memory).
fn bits_to_float(x: i64) (r: f64)
{
    if CELL == 0 {
        mut CELL = __os_alloc(8)
    }
    __mem_store(CELL, x)
    mut r = view([f64], CELL, 1)[0]
}

// Read size bytes of the file at path into buf.  Returns the number of
// bytes read, or -1 when the file cannot be opened.
fn read_file(path: string, buf: i64, size: i64) (r: i64)
{
    let fd: i64 = 0
    let got: i64 = 0
    let n: i64 = 0
    mut r = -1
    mut fd = __os_open(path, 0)
    if fd >= 0 {
        mut got = 0
        mut n = 1
        while n > 0 {
            mut n = __os_read(fd, buf + got, size - got)
            if n > 0 {
                mut got = got + n
            }
            if got >= size {
                mut n = 0
            }
        }
        mut n = __os_close(fd)
        mut r = got
    }
}

fn write_file(path: string, buf: i64, size: i64) (r: i64)
{
    let fd: i64 = 0
    let put: i64 = 0
    let n: i64 = 0
    mut r = -1
    mut fd = __os_create(path, 420)
    if fd >= 0 {
        mut put = 0
        mut n = 1
        while n > 0 {
            mut n = __os_write(fd, buf + put, size - put)
            if n > 0 {
                mut put = put + n
            }
            if put >= size {
                mut n = 0
            }
        }
        mut n = __os_close(fd)
        mut r = put
    }
}

fn copy_bytes(dst: i64, src: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i + 8 <= n {
        __mem_store(dst + i, __mem_load(src + i))
        mut i = i + 8
    }
    while i < n {
        __byte_store(dst, i, __byte_load(src, i))
        mut i = i + 1
    }
    mut r = 0
}

// Kernel 21: rows times cols of the q8 matrix and the q8 vector of same
// (see CASES above).
fn run_q8(dst: i64, a: i64, b: i64, w: i64, rows: i64, cols: i64, same: i64) (r: i64)
{
    let m: i64 = 0
    let x: i64 = 0
    let size: i64 = 0
    let i: i64 = 0
    if Q8MEM == 0 {
        mut Q8MEM = __os_alloc(65536)
    }
    // at odd addresses, as the data
    mut m = w
    mut x = a
    if same == 0 {
        mut size = q8_size(cols)
        mut x = Q8MEM + 1
        mut m = Q8MEM + 1 + size
        if cols > 0 {
            mut r = __vec_f32_to_q8(x, b, cols)
            mut i = 0
            while i < rows {
                mut r = __vec_bf16_to_q8(m + i * size, w + i * cols * 2, cols)
                mut i = i + 1
            }
        }
    }
    mut r = __vec_matvec_q8(dst, m, x, rows, cols)
}

// One case of a kernel that writes to a destination.  The destination is
// at buf + 32, behind 8 guard words; ow words and 8 more guard words
// follow.  Returns what the kernel returned.
fn run_dst(kind: i64, buf: i64, a: i64, b: i64, w: i64, n: i64, sbits: i64, same: i64, ow: i64) (r: i64)
{
    let nn: i64 = 0
    let i: i64 = 0
    let dst: i64 = 0
    let src: i64 = 0
    let s: f64 = 0.0
    mut nn = n
    if nn < 0 {
        mut nn = 0
    }
    // guard words 0x7FC0DEAD, two at a time, over the whole buffer
    mut i = 0
    while i < (ow + 18) * 4 {
        __mem_store(buf + i, 0x7FC0DEAD7FC0DEAD)
        mut i = i + 8
    }
    mut dst = buf + 32
    mut src = a
    if same == 1 {
        mut r = copy_bytes(dst, a, nn * 4)
        mut src = dst
    }
    if same == 2 {
        mut src = b
    }
    mut s = bits_to_float(sbits)
    mut r = 99
    if kind == 7 { mut r = __vec_add_f32(dst, src, b, n) }
    if kind == 8 { mut r = __vec_sub_f32(dst, src, b, n) }
    if kind == 9 { mut r = __vec_mul_f32(dst, src, b, n) }
    if kind == 10 { mut r = __vec_scale_f32(dst, src, s, n) }
    if kind == 11 {
        mut r = copy_bytes(dst, a, nn * 4)
        mut r = __vec_axpy_f32(dst, s, b, n)
    }
    if kind == 12 { mut r = __vec_sqrt_f32(dst, src, n) }
    if kind == 13 { mut r = __vec_bf16_to_f32(dst, w, n) }
    if kind == 14 { mut r = __vec_fill_f32(dst, s, n) }
    if kind == 15 { mut r = __vec_exp_f32(dst, src, n) }
    if kind == 16 { mut r = __vec_tanh_f32(dst, src, n) }
    if kind == 17 { mut r = __vec_gelu_tanh_f32(dst, src, n) }
    if kind == 18 { mut r = __vec_matvec_bf16_f32(dst, w, b, n, sbits) }
    if kind == 19 { mut r = __vec_f32_to_q8(dst, a, n) }
    if kind == 20 { mut r = __vec_bf16_to_q8(dst, w, n) }
    if kind == 21 { mut r = run_q8(dst, a, b, w, n, sbits, same) }
    if kind == 22 { mut r = __vec_f32_to_q8k(dst, a, n) }
    if kind == 23 { mut r = run_q4k(dst, b, w, n, sbits) }
    if kind == 24 { mut r = run_q6k(dst, b, w, n, sbits) }
    if kind == 25 { mut r = run_q40(dst, b, w, n, sbits) }
}

// Kernel 24: rows times cols of the Q6_K rows at w and b made q8k.
fn run_q6k(dst: i64, b: i64, w: i64, rows: i64, cols: i64) (r: i64)
{
    if Q8MEM == 0 {
        mut Q8MEM = __os_alloc(65536)
    }
    mut r = 0
    if cols > 0 {
        mut r = __vec_f32_to_q8k(Q8MEM + 1, b, cols)
    }
    mut r = __vec_matvec_q6k(dst, w, Q8MEM + 1, rows, cols)
}

// Kernel 25: rows times cols of the Q4_0 rows at w and b made q8.
fn run_q40(dst: i64, b: i64, w: i64, rows: i64, cols: i64) (r: i64)
{
    if Q8MEM == 0 {
        mut Q8MEM = __os_alloc(65536)
    }
    mut r = 0
    if cols > 0 {
        mut r = __vec_f32_to_q8(Q8MEM + 1, b, cols)
    }
    mut r = __vec_matvec_q4_0(dst, w, Q8MEM + 1, rows, cols)
}

// Kernel 23: rows times cols of the Q4_K rows at w and b made q8k.
fn run_q4k(dst: i64, b: i64, w: i64, rows: i64, cols: i64) (r: i64)
{
    if Q8MEM == 0 {
        mut Q8MEM = __os_alloc(65536)
    }
    mut r = 0
    if cols > 0 {
        mut r = __vec_f32_to_q8k(Q8MEM + 1, b, cols)
    }
    mut r = __vec_matvec_q4k(dst, w, Q8MEM + 1, rows, cols)
}

fn main(args: [string]) (r: i64)
{
    let head: i64 = 0
    let n_all: i64 = 0
    let count: i64 = 0
    let out_size: i64 = 0
    let raw: i64 = 0
    let av: i64 = 0
    let bv: i64 = 0
    let wv: i64 = 0
    let cases: i64 = 0
    let out: i64 = 0
    let pos: i64 = 0
    let buf: i64 = 0
    let c: i64 = 0
    let rec: i64 = 0
    let kind: i64 = 0
    let off: i64 = 0
    let n: i64 = 0
    let nn: i64 = 0
    let ow: i64 = 0
    let d: f64 = 0.0
    let k: i64 = 0
    let bad: i64 = 0
    mut bad = 0
    if args.len < 4 {
        mut bad = 2
    }
    if bad == 0 {
        mut head = __os_alloc(64)
        if read_file(args[2], head, 32) != 32 {
            mut bad = 3
        }
    }
    if bad == 0 {
        mut n_all = __mem_load(head)
        mut count = __mem_load(head + 8)
        mut out_size = __mem_load(head + 16)
        // one byte in front of the data, so that every address is odd
        mut raw = __os_alloc(n_all * 10 + 64)
        if read_file(args[1], raw + 1, n_all * 10) != n_all * 10 {
            mut bad = 3
        }
        mut av = raw + 1
        mut bv = av + n_all * 4
        mut wv = bv + n_all * 4
        mut cases = __os_alloc(32 + count * 40 + 64)
        if read_file(args[2], cases, 32 + count * 40) != 32 + count * 40 {
            mut bad = 3
        }
        mut out = __os_alloc(out_size + 64)
        mut buf = __os_alloc((n_all + 32) * 4 + 64)
    }
    mut pos = 0
    mut c = 0
    while c < count {
        if bad == 0 {
            mut rec = cases + 32 + c * 40
            mut kind = __mem_load(rec)
            mut off = __mem_load(rec + 8)
            mut n = __mem_load(rec + 16)
            mut nn = n
            if nn < 0 {
                mut nn = 0
            }
            if kind <= 6 {
                if kind == 1 { mut d = __vec_dot_f32(av + off * 4, bv + off * 4, n) }
                if kind == 2 { mut d = __vec_sumsq_f32(av + off * 4, n) }
                if kind == 3 { mut d = __vec_dot_bf16_f32(wv + off * 2, bv + off * 4, n) }
                if kind == 4 { mut d = __vec_sum_f32(av + off * 4, n) }
                if kind == 5 { mut d = __vec_max_f32(av + off * 4, n) }
                if kind == 6 {
                    mut k = __vec_argmax_f32(av + off * 4, n)
                    __mem_store(out + pos, k)
                } else {
                    __mem_store(out + pos, d)
                }
                mut pos = pos + 8
            } else {
                mut ow = nn
                if kind == 19 {
                    mut ow = (q8_size(n) + 3) / 4
                }
                if kind == 20 {
                    mut ow = (q8_size(n) + 3) / 4
                }
                if kind == 22 {
                    mut ow = nn / 256 * 76
                }
                mut k = run_dst(kind, buf, av + off * 4, bv + off * 4, wv + off * 2, n, __mem_load(rec + 24), __mem_load(rec + 32), ow)
                if k != 0 {
                    mut bad = 4
                }
                mut k = copy_bytes(out + pos, buf, (ow + 16) * 4)
                mut pos = pos + (ow + 16) * 4
            }
        }
        mut c = c + 1
    }
    if bad == 0 {
        if pos != out_size {
            mut bad = 5
        }
    }
    if bad == 0 {
        if write_file(args[3], out, out_size) != out_size {
            mut bad = 3
        }
    }
    mut r = bad
}
