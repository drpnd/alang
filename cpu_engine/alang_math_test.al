// alang_math_test.al — Simple unit tests for pure alang math library

fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(4, fd, buf, len)
}

fn print_str(s: i64) {
    let len: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 { mut len = len + 1 }
    let w: i64 = 0
    mut w = sys_write(1, s, len)
}

fn print_int(n: i64) {
    let buf: i64 = 0
    mut buf = __malloc(32)
    let i: i64 = 30
    mut i = 30
    __byte_store(buf, 30, 0)
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 28
    }
    let isneg: i64 = 0
    mut isneg = 0
    if n < 0 {
        mut isneg = 1
        mut n = 0 - n
    }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if i == 30 { mut i = 29 }
    if isneg == 1 {
        mut i = i - 1
        __byte_store(buf, i, 45)
    }
    let w: i64 = 0
    mut w = sys_write(1, buf + i, 30 - i)
}

fn print_nl() {
    let nl: i64 = 0
    mut nl = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    let w: i64 = 0
    mut w = sys_write(1, nl, 1)
}

fn print_f32(val: f32) {
    let scaled: i64 = 0
    mut scaled = val * 1000
    print_int(scaled)
}

fn test_sqrt() {
    let s: i64 = 0
    mut s = __malloc(16)
    __byte_store(s, 0, 115)  // s
    __byte_store(s, 1, 113)  // q
    __byte_store(s, 2, 58)   // :
    __byte_store(s, 3, 32)   // space
    __byte_store(s, 4, 0)
    print_str(s)
    let v: f32 = 0.0
    mut v = alang_sqrt(9.0)
    print_f32(v)
    print_nl()
}

fn test_exp() {
    let s: i64 = 0
    mut s = __malloc(16)
    __byte_store(s, 0, 101)  // e
    __byte_store(s, 1, 120)  // x
    __byte_store(s, 2, 112)  // p
    __byte_store(s, 3, 58)   // :
    __byte_store(s, 4, 32)   // space
    __byte_store(s, 5, 0)
    print_str(s)
    let v: f32 = 0.0
    mut v = alang_exp(-1.0)
    print_f32(v)
    print_nl()
}

fn test_tanh() {
    let s: i64 = 0
    mut s = __malloc(16)
    __byte_store(s, 0, 116)  // t
    __byte_store(s, 1, 97)   // a
    __byte_store(s, 2, 110)  // n
    __byte_store(s, 3, 104)  // h
    __byte_store(s, 4, 58)   // :
    __byte_store(s, 5, 32)   // space
    __byte_store(s, 6, 0)
    print_str(s)
    let v: f32 = 0.0
    mut v = alang_tanh(1.0)
    print_f32(v)
    print_nl()
}

fn test_argmax() {
    let s: i64 = 0
    mut s = __malloc(16)
    __byte_store(s, 0, 97)   // a
    __byte_store(s, 1, 109)  // m
    __byte_store(s, 2, 97)   // a
    __byte_store(s, 3, 120)  // x
    __byte_store(s, 4, 58)   // :
    __byte_store(s, 5, 32)   // space
    __byte_store(s, 6, 0)
    print_str(s)
    let ax: i64 = 0
    mut ax = __malloc(12)
    __mem_store_f32(ax, 1.0)
    __mem_store_f32(ax + 4, 3.0)
    __mem_store_f32(ax + 8, 2.0)
    let am: i64 = 0
    mut am = argmax(ax, 3)
    print_int(am)
    print_nl()
}

fn main(argc: i32, argv: i64) (r: i32) {
    test_sqrt()
    test_exp()
    test_tanh()
    test_argmax()
    mut r = 0
}
