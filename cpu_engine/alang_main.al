// alang_main.al — Entry point for pure alang Gemma-4 inference
// Simplified to reduce register pressure

fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(4, fd, buf, len)
}

fn print_str(s: i64) {
                let len: i64 = 0
    while __byte_load(s, len) != 0 { mut len = len + 1 }
                let w: i64 = sys_write(1, s, len)
}

fn print_int(n: i64) {
                let buf: i64 = __malloc(32)
    __byte_store(buf, 30, 0)
                let i: i64 = 30
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 28
    }
                let isneg: i64 = 0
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
                let w: i64 = sys_write(1, buf + i, 30 - i)
}

fn print_nl() {
                let nl: i64 = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
                let w: i64 = sys_write(1, nl, 1)
}

fn main(argc: i32, argv: i64) (r: i32) {
    // Print banner
                let b: i64 = __malloc(32)
    __byte_store(b, 0, 71)
    __byte_store(b, 1, 101)
    __byte_store(b, 2, 109)
    __byte_store(b, 3, 109)
    __byte_store(b, 4, 97)
    __byte_store(b, 5, 45)
    __byte_store(b, 6, 52)
    __byte_store(b, 7, 0)
    print_str(b)
    print_nl()

    if argc < 2 {
        mut r = 1
        return
    }

    // Get model path
                let mp: i64 = __mem_load(argv + 8)

    // Loading message
    __byte_store(b, 0, 76)
    __byte_store(b, 1, 111)
    __byte_store(b, 2, 97)
    __byte_store(b, 3, 100)
    __byte_store(b, 4, 105)
    __byte_store(b, 5, 110)
    __byte_store(b, 6, 103)
    __byte_store(b, 7, 0)
    print_str(b)
    print_nl()

    // Initialize and load model
    alang_init()
    alang_load_model(mp)

    // Check if loaded
    if g_embed_offset < 0 {
        __byte_store(b, 0, 70)
        __byte_store(b, 1, 97)
        __byte_store(b, 2, 105)
        __byte_store(b, 3, 108)
        __byte_store(b, 4, 0)
        print_str(b)
        print_nl()
        mut r = 1
        return
    }

    __byte_store(b, 0, 79)
    __byte_store(b, 1, 75)
    __byte_store(b, 2, 0)
    print_str(b)
    print_nl()

    // Run forward pass
                let tok: i64 = alang_forward(2, 0)
    __byte_store(b, 0, 88)  // X (before layers)
    __byte_store(b, 1, 58)  // :
    __byte_store(b, 2, 0)
    print_str(b)
    print_int(g_dbg_embed)
    print_nl()
    __byte_store(b, 0, 84)  // T
    __byte_store(b, 1, 111) // o
    __byte_store(b, 2, 107) // k
    __byte_store(b, 3, 58)  // :
    __byte_store(b, 4, 0)
    print_str(b)
    print_int(tok)
    print_nl()

    mut r = 0
}
