// alang_math_test.al — Test the pure alang math library
// Links with alang_math.al and libm only (no C++ engine)

fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(4, fd, buf, len)
}

fn print_str(s: i64) (r: i64) {
    let len: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    mut r = sys_write(1, s, len)
}

fn print_int(n: i64) (r: i64) {
    let buf: i64 = 0
    mut buf = __malloc(32)
    let i: i64 = 30
    mut i = 30
    __byte_store(buf, 30, 0)
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 28
    }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if i == 30 {
        mut i = 29
    }
    mut r = sys_write(1, buf + i, 30 - i)
}

fn print_f32(val: f32) {
    // Print f32 as integer * 1000 (simple fixed-point)
    let scaled: i64 = 0
    mut scaled = val * 1000
    print_int(scaled)
}

fn print_line(s: i64) {
    let r: i64 = 0
    mut r = print_str(s)
    let nl: i64 = 0
    mut nl = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    mut r = print_str(nl)
}

fn main(argc: i32, argv: i64) (r: i32) {
    let title: i64 = 0
    mut title = __malloc(64)
    // "alang Math Library Test"
    __byte_store(title, 0, 97)
    __byte_store(title, 1, 108)
    __byte_store(title, 2, 97)
    __byte_store(title, 3, 110)
    __byte_store(title, 4, 103)
    __byte_store(title, 5, 32)
    __byte_store(title, 6, 77)
    __byte_store(title, 7, 97)
    __byte_store(title, 8, 116)
    __byte_store(title, 9, 104)
    __byte_store(title, 10, 32)
    __byte_store(title, 11, 84)
    __byte_store(title, 12, 101)
    __byte_store(title, 13, 115)
    __byte_store(title, 14, 116)
    __byte_store(title, 15, 0)
    print_line(title)

    // Test 1: matmul 2x3 @ 3x2 = 2x2
    // A = [[1,2,3],[4,5,6]], B = [[7,8],[9,10],[11,12]]
    // C = [[58,64],[139,154]]
    let a: i64 = 0
    mut a = __malloc(24)  // 6 f32
    __mem_store_f32(a + 0, 1)
    __mem_store_f32(a + 4, 2)
    __mem_store_f32(a + 8, 3)
    __mem_store_f32(a + 12, 4)
    __mem_store_f32(a + 16, 5)
    __mem_store_f32(a + 20, 6)

    let b: i64 = 0
    mut b = __malloc(24)  // 6 f32
    __mem_store_f32(b + 0, 7)
    __mem_store_f32(b + 4, 8)
    __mem_store_f32(b + 8, 9)
    __mem_store_f32(b + 12, 10)
    __mem_store_f32(b + 16, 11)
    __mem_store_f32(b + 20, 12)

    let c: i64 = 0
    mut c = __malloc(16)  // 4 f32

    matmul(a, b, c, 2, 3, 2)

    // Verify: C[0][0] should be 58, C[1][1] should be 154
    let c00: f32 = 0
    mut c00 = __mem_load_f32(c)
    let c11: f32 = 0
    mut c11 = __mem_load_f32(c + 12)

    let r1: i64 = 0
    mut r1 = __malloc(32)
    // "matmul: "
    __byte_store(r1, 0, 109)
    __byte_store(r1, 1, 97)
    __byte_store(r1, 2, 116)
    __byte_store(r1, 3, 109)
    __byte_store(r1, 4, 117)
    __byte_store(r1, 5, 108)
    __byte_store(r1, 6, 58)
    __byte_store(r1, 7, 32)
    __byte_store(r1, 8, 0)
    print_str(r1)
    print_f32(c00)
    let sp: i64 = 0
    mut sp = __malloc(2)
    __byte_store(sp, 0, 32)
    __byte_store(sp, 1, 0)
    print_str(sp)
    print_f32(c11)
    print_line(sp)

    // Test 2: rmsnorm
    let x: i64 = 0
    mut x = __malloc(12)  // 3 f32
    __mem_store_f32(x, 3)
    __mem_store_f32(x + 4, 4)
    __mem_store_f32(x + 8, 0)
    let w: i64 = 0
    mut w = __malloc(12)
    __mem_store_f32(w, 1)
    __mem_store_f32(w + 4, 1)
    __mem_store_f32(w + 8, 1)
    let out: i64 = 0
    mut out = __malloc(12)
    rmsnorm(x, w, out, 3, 0.00001)

    let r2: i64 = 0
    mut r2 = __malloc(32)
    // "rmsnorm[0]: "
    __byte_store(r2, 0, 114)
    __byte_store(r2, 1, 109)
    __byte_store(r2, 2, 115)
    __byte_store(r2, 3, 110)
    __byte_store(r2, 4, 111)
    __byte_store(r2, 5, 114)
    __byte_store(r2, 6, 109)
    __byte_store(r2, 7, 58)
    __byte_store(r2, 8, 0)
    print_str(r2)
    let out0: f32 = 0
    mut out0 = __mem_load_f32(out)
    print_f32(out0)
    print_line(sp)

    // Test 3: softmax
    let sx: i64 = 0
    mut sx = __malloc(12)
    __mem_store_f32(sx, 1)
    __mem_store_f32(sx + 4, 2)
    __mem_store_f32(sx + 8, 3)
    softmax(sx, 3)
    let r3: i64 = 0
    mut r3 = __malloc(32)
    // "softmax[0]: "
    __byte_store(r3, 0, 115)
    __byte_store(r3, 1, 111)
    __byte_store(r3, 2, 102)
    __byte_store(r3, 3, 116)
    __byte_store(r3, 4, 109)
    __byte_store(r3, 5, 97)
    __byte_store(r3, 6, 120)
    __byte_store(r3, 7, 58)
    __byte_store(r3, 8, 0)
    print_str(r3)
    let sm0: f32 = 0
    mut sm0 = __mem_load_f32(sx)
    print_f32(sm0)
    print_line(sp)

    // Test 4: argmax
    let ax: i64 = 0
    mut ax = __malloc(12)
    __mem_store_f32(ax, 1)
    __mem_store_f32(ax + 4, 3)
    __mem_store_f32(ax + 8, 2)
    let am: i64 = 0
    mut am = argmax(ax, 3)
    let r4: i64 = 0
    mut r4 = __malloc(32)
    // "argmax: "
    __byte_store(r4, 0, 97)
    __byte_store(r4, 1, 114)
    __byte_store(r4, 2, 103)
    __byte_store(r4, 3, 109)
    __byte_store(r4, 4, 97)
    __byte_store(r4, 5, 120)
    __byte_store(r4, 6, 58)
    __byte_store(r4, 7, 0)
    print_str(r4)
    print_int(am)
    print_line(sp)

    let done: i64 = 0
    mut done = __malloc(8)
    // "Done."
    __byte_store(done, 0, 68)
    __byte_store(done, 1, 111)
    __byte_store(done, 2, 110)
    __byte_store(done, 3, 101)
    __byte_store(done, 4, 46)
    __byte_store(done, 5, 0)
    print_line(done)

    mut r = 0
}
