// Minimal main for testing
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
    if n < 0 { mut isneg = 1; mut n = 0 - n }
    if n == 0 { __byte_store(buf, 29, 48); mut i = 29 }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if isneg == 1 { mut i = i - 1; __byte_store(buf, i, 45) }
    let w: i64 = sys_write(1, buf + i, 30 - i)
}
fn print_nl() {
    let nl: i64 = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    let w: i64 = sys_write(1, nl, 1)
}
fn print_byte(c: i64) {
    let b: i64 = __malloc(1)
    __byte_store(b, 0, c)
    let w: i64 = sys_write(1, b, 1)
}

fn main(argc: i32, argv: i64) (r: i32) {
    let b: i64 = __malloc(16)
    __byte_store(b, 0, 71)
    __byte_store(b, 1, 0)
    print_str(b)
    print_nl()
    if argc < 2 {
        mut r = 1
        return
    }
    let mp: i64 = __mem_load(argv + 8)
    __byte_store(b, 0, 76)
    __byte_store(b, 1, 0)
    print_str(b)
    print_nl()
    alang_init()
    alang_load_model(mp)
    alang_reset_kv()
    if g_embed_offset < 0 {
        __byte_store(b, 0, 70)
        __byte_store(b, 1, 0)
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
    // Run one forward pass with BOS token
    let tok: i64 = alang_forward(2, 0)
    print_int(tok)
    print_nl()
    mut r = 0
}
