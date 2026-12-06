// alang_main.al — Entry point for pure alang Gemma-4 inference
// No C/C++, no Python. Only libc malloc/fopen/fread for I/O.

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

fn main(argc: i32, argv: i64) (r: i32) {
    // Print banner
    let banner: i64 = 0
    mut banner = __malloc(64)
    // "Gemma-4 Pure Alang Inference"
    __byte_store(banner, 0, 71)   // G
    __byte_store(banner, 1, 101)  // e
    __byte_store(banner, 2, 109)  // m
    __byte_store(banner, 3, 109)  // m
    __byte_store(banner, 4, 97)   // a
    __byte_store(banner, 5, 45)   // -
    __byte_store(banner, 6, 52)   // 4
    __byte_store(banner, 7, 32)   // space
    __byte_store(banner, 8, 80)   // P
    __byte_store(banner, 9, 117)  // u
    __byte_store(banner, 10, 114) // r
    __byte_store(banner, 11, 101) // e
    __byte_store(banner, 12, 32)  // space
    __byte_store(banner, 13, 65)  // A
    __byte_store(banner, 14, 108) // l
    __byte_store(banner, 15, 97)  // a
    __byte_store(banner, 16, 110) // n
    __byte_store(banner, 17, 103) // g
    __byte_store(banner, 18, 0)
    print_str(banner)
    print_nl()

    // Check args
    if argc < 2 {
        let usage: i64 = 0
        mut usage = __malloc(48)
        __byte_store(usage, 0, 85)  // U
        __byte_store(usage, 1, 115) // s
        __byte_store(usage, 2, 97)  // a
        __byte_store(usage, 3, 103) // g
        __byte_store(usage, 4, 101) // e
        __byte_store(usage, 5, 58)  // :
        __byte_store(usage, 6, 32)  // space
        __byte_store(usage, 7, 0)
        print_str(usage)
        // Print program name from argv[0]
        let prog: i64 = 0
        mut prog = __mem_load(argv)
        print_str(prog)
        print_str(usage)  // reuse for space
        __byte_store(usage, 0, 60)  // <
        __byte_store(usage, 1, 109) // m
        __byte_store(usage, 2, 111) // o
        __byte_store(usage, 3, 100) // d
        __byte_store(usage, 4, 101) // e
        __byte_store(usage, 5, 108) // l
        __byte_store(usage, 6, 62)  // >
        __byte_store(usage, 7, 0)
        print_str(usage)
        print_nl()
        mut r = 1
        return
    }

    // Get model path from argv[1]
    let model_path: i64 = 0
    mut model_path = __mem_load(argv + 8)

    // Print loading message
    let loading: i64 = 0
    mut loading = __malloc(16)
    __byte_store(loading, 0, 76)  // L
    __byte_store(loading, 1, 111) // o
    __byte_store(loading, 2, 97)  // a
    __byte_store(loading, 3, 100) // d
    __byte_store(loading, 4, 105) // i
    __byte_store(loading, 5, 110) // n
    __byte_store(loading, 6, 103) // g
    __byte_store(loading, 7, 46)  // .
    __byte_store(loading, 8, 46)  // .
    __byte_store(loading, 9, 46)  // .
    __byte_store(loading, 10, 0)
    print_str(loading)
    print_nl()

    // Initialize buffers
    alang_init()

    // Load model
    let fail: i64 = 0
    mut fail = __malloc(16)
    __byte_store(fail, 0, 70)  // F
    __byte_store(fail, 1, 97)  // a
    __byte_store(fail, 2, 105) // i
    __byte_store(fail, 3, 108) // l
    __byte_store(fail, 4, 33)  // !
    __byte_store(fail, 5, 0)

    // Check if file exists by trying to open it
    let rb_str: i64 = 0
    mut rb_str = __malloc(3)
    __byte_store(rb_str, 0, 114)  // r
    __byte_store(rb_str, 1, 98)   // b
    __byte_store(rb_str, 2, 0)
    let test_fp: i64 = 0
    mut test_fp = __fopen(model_path, rb_str)
    if test_fp == 0 {
        print_str(fail)
        let s: i64 = 0
        mut s = __malloc(16)
        __byte_store(s, 0, 32)  // space
        __byte_store(s, 1, 102) // f
        __byte_store(s, 2, 112) // p
        __byte_store(s, 3, 61)  // =
        __byte_store(s, 4, 48)  // 0
        __byte_store(s, 5, 0)
        print_str(s)
        print_nl()
        mut r = 1
        return
    }

    let ok_str: i64 = 0
    mut ok_str = __malloc(16)
    __byte_store(ok_str, 0, 102) // f
    __byte_store(ok_str, 1, 112) // p
    __byte_store(ok_str, 2, 61)  // =
    __byte_store(ok_str, 3, 0)
    print_str(ok_str)
    print_int(test_fp)
    print_nl()

    alang_load_model(model_path)

    let ok: i64 = 0
    mut ok = __malloc(8)
    __byte_store(ok, 0, 79)  // O
    __byte_store(ok, 1, 75)  // K
    __byte_store(ok, 2, 0)
    print_str(ok)
    print_nl()

    // Run forward pass with BOS token (2) at position 0
    let tok: i64 = 0
    mut tok = alang_forward(2, 0)
    let tok_s: i64 = 0
    mut tok_s = __malloc(16)
    __byte_store(tok_s, 0, 84)  // T
    __byte_store(tok_s, 1, 111) // o
    __byte_store(tok_s, 2, 107) // k
    __byte_store(tok_s, 3, 58)  // :
    __byte_store(tok_s, 4, 32)  // space
    __byte_store(tok_s, 5, 0)
    print_str(tok_s)
    print_int(tok)
    print_nl()

    mut r = 0
}
