let g_sys_write: i64 = 4
let g_sys_close: i64 = 6
let g_pass_count: i64 = 0
let g_fail_count: i64 = 0

fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(g_sys_write, fd, buf, len)
}
fn sys_close(fd: i64) (r: i64) {
    mut r = __syscall(g_sys_close, fd)
}
fn mkstr(c0: i64, c1: i64, c2: i64, c3: i64, c4: i64, c5: i64, c6: i64) (r: i64) {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, c0)
    __byte_store(s, 1, c1)
    __byte_store(s, 2, c2)
    __byte_store(s, 3, c3)
    __byte_store(s, 4, c4)
    __byte_store(s, 5, c5)
    __byte_store(s, 6, c6)
    __byte_store(s, 7, 0)
    mut r = s
}
fn print_str(s: i64) {
    let len: i64 = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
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
fn print_pass(name: i64) {
    let p: i64 = mkstr(80, 65, 83, 83, 32, 0, 0)
    print_str(p)
    print_str(name)
    print_nl()
    mut g_pass_count = g_pass_count + 1
}
fn print_fail(name: i64) {
    let f: i64 = mkstr(70, 65, 73, 76, 32, 0, 0)
    print_str(f)
    print_str(name)
    print_nl()
    mut g_fail_count = g_fail_count + 1
}

fn test_free() {
    let name: i64 = mkstr(102, 114, 101, 101, 0, 0, 0)
    let p: i64 = __malloc(64)
    if p == 0 {
        print_fail(name)
        return
    }
    __mem_store(p, 42)
    __mem_store(p + 8, 99)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 8)
    __free(p)
    if v0 == 42 {
        if v1 == 99 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}

fn test_alloca() {
    let name: i64 = mkstr(97, 108, 108, 111, 99, 97, 0)
    let p: i64 = __alloca(64)
    if p == 0 {
        print_fail(name)
        return
    }
    __mem_store(p, 1234)
    __byte_store(p, 8, 65)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __byte_load(p, 8)
    if v0 == 1234 {
        if v1 == 65 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}

fn test_strlen() {
    let name: i64 = mkstr(115, 116, 114, 108, 101, 110, 0)
    let s: i64 = mkstr(72, 101, 108, 108, 111, 0, 0)
    let len: i64 = __strlen(s)
    if len == 5 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn test_str_get() {
    let name: i64 = mkstr(115, 116, 114, 103, 101, 116, 0)
    let s: i64 = mkstr(65, 66, 67, 68, 69, 0, 0)
    let c0: i64 = __str_get(s, 0)
    let c4: i64 = __str_get(s, 4)
    if c0 == 65 {
        if c4 == 69 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}

fn test_stderr() {
    let name: i64 = mkstr(115, 116, 100, 101, 114, 114, 0)
    let msg: i64 = __malloc(8)
    __byte_store(msg, 0, 69)
    __byte_store(msg, 1, 82)
    __byte_store(msg, 2, 82)
    __byte_store(msg, 3, 0)
    let w: i64 = sys_write(2, msg, 3)
    if w == 3 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn test_zero_write() {
    let name: i64 = mkstr(122, 108, 119, 114, 105, 116, 101)
    let msg: i64 = __malloc(4)
    __byte_store(msg, 0, 88)
    let w: i64 = sys_write(1, msg, 0)
    if w == 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn test_store_bf16() {
    let name: i64 = mkstr(115, 98, 102, 49, 54, 115, 0)
    let buf: i64 = __malloc(8)
    __store_bf16(buf, 1.5)
    let b0: i64 = __byte_load(buf, 0)
    let b1: i64 = __byte_load(buf, 1)
    if b0 == 192 {
        if b1 == 63 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}

fn test_trunc_bf16() {
    let name: i64 = mkstr(116, 114, 110, 99, 98, 102, 0)
    let val: f32 = 3.14159265
    let trunc: f32 = __trunc_bf16(val)
    let diff: f32 = val - trunc
    if diff < 0.0 {
        let neg: f32 = 0 - diff
        mut diff = neg
    }
    let thresh: f32 = 0.02
    if diff < thresh {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn test_malloc_reuse() {
    let name: i64 = mkstr(109, 97, 108, 108, 111, 99, 114)
    let p1: i64 = __malloc(64)
    __mem_store(p1, 111)
    __free(p1)
    let p2: i64 = __malloc(64)
    __mem_store(p2, 222)
    let v: i64 = __mem_load(p2)
    __free(p2)
    if v == 222 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn test_mem64() {
    let name: i64 = mkstr(109, 101, 109, 54, 52, 98, 0)
    let p: i64 = __malloc(32)
    __mem_store(p, 9223372036854775807)
    __mem_store(p + 8, 9223372036854775806)
    __mem_store(p + 16, 1)
    __mem_store(p + 24, 0)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 8)
    let v2: i64 = __mem_load(p + 16)
    let v3: i64 = __mem_load(p + 24)
    __free(p)
    if v0 == 9223372036854775807 {
        if v1 == 9223372036854775806 {
            if v2 == 1 {
                if v3 == 0 {
                    print_pass(name)
                    return
                }
            }
        }
    }
    print_fail(name)
}

fn test_close_invalid() {
    let name: i64 = mkstr(99, 108, 105, 110, 118, 97, 0)
    let ret: i64 = sys_close(999)
    if ret < 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn main(argc: i32, argv: i64) (r: i32) {
    let hdr: i64 = mkstr(83, 89, 83, 86, 51, 0, 0)
    print_str(hdr)
    print_nl()

    test_free()
    test_alloca()
    test_strlen()
    test_str_get()
    test_stderr()
    test_zero_write()
    test_store_bf16()
    test_trunc_bf16()
    test_malloc_reuse()
    test_mem64()
    test_close_invalid()

    let sep: i64 = mkstr(45, 45, 45, 0, 0, 0, 0)
    print_str(sep)
    print_nl()
    let pl: i64 = mkstr(80, 97, 115, 115, 58, 32, 0)
    print_str(pl)
    print_int(g_pass_count)
    print_nl()
    let fl: i64 = mkstr(70, 97, 105, 108, 58, 32, 0)
    print_str(fl)
    print_int(g_fail_count)
    print_nl()

    if g_fail_count == 0 {
        let ap: i64 = mkstr(65, 76, 76, 32, 80, 65, 83)
        print_str(ap)
        print_nl()
    }

    mut r = 0
}
