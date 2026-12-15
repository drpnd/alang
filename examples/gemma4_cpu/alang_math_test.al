// alang_math_test.al — Unit tests for pure alang math library

let g_sys_write: i64 = 4

fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(g_sys_write, fd, buf, len)
}

fn print_str(s: i64) {
    let len: i64 = 0
    while __byte_load(s, len) != 0 { mut len = len + 1 }
    let w: i64 = sys_write(1, s, len)
}

fn print_int(n: i64) {
    let buf: i64 = __malloc(32)
    let i: i64 = 30
    __byte_store(buf, 30, 0)
    let isneg: i64 = 0
    if n < 0 {
        mut isneg = 1
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 29
    }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if isneg == 1 {
        mut i = i - 1
        __byte_store(buf, i, 45)
    }
    let w: i64 = sys_write(1, buf + i, 30 - i)
}

fn print_nl() {
    let nl: i64 = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    let w: i64 = sys_write(1, nl, 1)
}

fn print_f32(val: f32) {
    let scaled: i64 = val * 1000
    print_int(scaled)
}

fn test_sqrt() {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, 115)
    __byte_store(s, 1, 113)
    __byte_store(s, 2, 58)
    __byte_store(s, 3, 32)
    __byte_store(s, 4, 0)
    print_str(s)
    print_f32(alang_sqrt(9.0))
    print_nl()
}

fn test_exp() {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, 101)
    __byte_store(s, 1, 120)
    __byte_store(s, 2, 112)
    __byte_store(s, 3, 58)
    __byte_store(s, 4, 32)
    __byte_store(s, 5, 0)
    print_str(s)
    print_f32(alang_exp(-1.0))
    print_nl()
}

fn test_tanh() {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, 116)
    __byte_store(s, 1, 97)
    __byte_store(s, 2, 110)
    __byte_store(s, 3, 104)
    __byte_store(s, 4, 58)
    __byte_store(s, 5, 32)
    __byte_store(s, 6, 0)
    print_str(s)
    print_f32(alang_tanh(1.0))
    print_nl()
}

fn test_argmax() {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, 97)
    __byte_store(s, 1, 109)
    __byte_store(s, 2, 120)
    __byte_store(s, 3, 58)
    __byte_store(s, 4, 32)
    __byte_store(s, 5, 0)
    print_str(s)
    let ax: i64 = __malloc(12)
    __mem_store_f32(ax, 1.0)
    __mem_store_f32(ax + 4, 3.0)
    __mem_store_f32(ax + 8, 2.0)
    print_int(argmax(ax, 3))
    print_nl()
}

fn test_matmul() {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, 109)
    __byte_store(s, 1, 109)
    __byte_store(s, 2, 58)
    __byte_store(s, 3, 32)
    __byte_store(s, 4, 0)
    print_str(s)
    let a: i64 = __malloc(12)
    __mem_store_f32(a, 1.0)
    __mem_store_f32(a + 4, 2.0)
    __mem_store_f32(a + 8, 3.0)
    let bt: i64 = __malloc(24)
    __mem_store_f32(bt, 7.0)
    __mem_store_f32(bt + 4, 9.0)
    __mem_store_f32(bt + 8, 11.0)
    __mem_store_f32(bt + 12, 8.0)
    __mem_store_f32(bt + 16, 10.0)
    __mem_store_f32(bt + 20, 12.0)
    let c: i64 = __malloc(8)
    matmul_transpose_b(a, bt, c, 1, 3, 2)
    print_f32(__mem_load_f32(c))
    let sp: i64 = __malloc(2)
    __byte_store(sp, 0, 32)
    __byte_store(sp, 1, 0)
    print_str(sp)
    print_f32(__mem_load_f32(c + 4))
    print_nl()
}

fn test_gelu() {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, 103)
    __byte_store(s, 1, 101)
    __byte_store(s, 2, 108)
    __byte_store(s, 3, 58)
    __byte_store(s, 4, 32)
    __byte_store(s, 5, 0)
    print_str(s)
    let gx: i64 = __malloc(4)
    __mem_store_f32(gx, 1.0)
    let gout: i64 = __malloc(4)
    gelu(gx, gout, 1)
    print_f32(__mem_load_f32(gout))
    print_nl()
}

fn test_rmsnorm() {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, 114)
    __byte_store(s, 1, 109)
    __byte_store(s, 2, 115)
    __byte_store(s, 3, 58)
    __byte_store(s, 4, 32)
    __byte_store(s, 5, 0)
    print_str(s)
    let x: i64 = __malloc(12)
    __mem_store_f32(x, 3.0)
    __mem_store_f32(x + 4, 4.0)
    __mem_store_f32(x + 8, 0.0)
    let w: i64 = __malloc(12)
    __mem_store_f32(w, 1.0)
    __mem_store_f32(w + 4, 1.0)
    __mem_store_f32(w + 8, 1.0)
    let out: i64 = __malloc(12)
    rmsnorm(x, w, out, 3, 0.00001)
    print_f32(__mem_load_f32(out))
    print_nl()
}

fn test_softmax() {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, 115)
    __byte_store(s, 1, 102)
    __byte_store(s, 2, 116)
    __byte_store(s, 3, 58)
    __byte_store(s, 4, 32)
    __byte_store(s, 5, 0)
    print_str(s)
    let sx: i64 = __malloc(12)
    __mem_store_f32(sx, 1.0)
    __mem_store_f32(sx + 4, 2.0)
    __mem_store_f32(sx + 8, 3.0)
    softmax(sx, 3)
    print_f32(__mem_load_f32(sx))
    print_nl()
}

fn main(argc: i32, argv: i64) (r: i32) {
    test_sqrt()
    test_exp()
    test_tanh()
    test_argmax()
    test_matmul()
    test_gelu()
    test_rmsnorm()
    test_softmax()
    mut r = 0
}
