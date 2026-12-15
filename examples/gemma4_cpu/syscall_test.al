// syscall_test.al - Comprehensive system call tests for alang
// Tests syscalls with enough locals to force SSA spilling on x86-64

let g_sys_write: i64 = 4
let g_sys_read: i64 = 3
let g_sys_open: i64 = 5
let g_sys_lseek: i64 = 199

let g_pass_count: i64 = 0
let g_fail_count: i64 = 0

fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(g_sys_write, fd, buf, len)
}

fn sys_read(fd: i64, buf: i64, count: i64) (r: i64) {
    mut r = __syscall(g_sys_read, fd, buf, count)
}

fn sys_open(path: i64, flags: i64) (r: i64) {
    if g_sys_open == 56 {
        mut r = __syscall(g_sys_open, 0 - 100, path, flags, 0)
    }
    else {
        mut r = __syscall(g_sys_open, path, flags, 0)
    }
}

fn sys_lseek(fd: i64, offset: i64, whence: i64) (r: i64) {
    mut r = __syscall(g_sys_lseek, fd, offset, whence)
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
    let p: i64 = __malloc(8)
    __byte_store(p, 0, 80)
    __byte_store(p, 1, 65)
    __byte_store(p, 2, 83)
    __byte_store(p, 3, 83)
    __byte_store(p, 4, 32)
    __byte_store(p, 5, 0)
    print_str(p)
    print_str(name)
    print_nl()
    mut g_pass_count = g_pass_count + 1
}

fn print_fail(name: i64) {
    let f: i64 = __malloc(8)
    __byte_store(f, 0, 70)
    __byte_store(f, 1, 65)
    __byte_store(f, 2, 73)
    __byte_store(f, 3, 76)
    __byte_store(f, 4, 32)
    __byte_store(f, 5, 0)
    print_str(f)
    print_str(name)
    print_nl()
    mut g_fail_count = g_fail_count + 1
}

fn test_write() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 119)
    __byte_store(name, 1, 114)
    __byte_store(name, 2, 105)
    __byte_store(name, 3, 116)
    __byte_store(name, 4, 101)
    __byte_store(name, 5, 0)
    let msg: i64 = __malloc(4)
    __byte_store(msg, 0, 72)
    __byte_store(msg, 1, 105)
    __byte_store(msg, 2, 0)
    let w: i64 = sys_write(1, msg, 2)
    print_nl()
    if w == 2 {
        print_pass(name)
    }
    else {
        print_fail(name)
    }
}

fn test_mem_roundtrip() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 109)
    __byte_store(name, 1, 101)
    __byte_store(name, 2, 109)
    __byte_store(name, 3, 0)
    let p: i64 = __malloc(8)
    __mem_store(p, 12345)
    let v: i64 = __mem_load(p)
    if v == 12345 {
        print_pass(name)
    }
    else {
        print_fail(name)
    }
}

fn test_byte_roundtrip() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 98)
    __byte_store(name, 1, 121)
    __byte_store(name, 2, 116)
    __byte_store(name, 3, 101)
    __byte_store(name, 4, 0)
    let p: i64 = __malloc(4)
    __byte_store(p, 0, 65)
    __byte_store(p, 1, 66)
    __byte_store(p, 2, 67)
    __byte_store(p, 3, 0)
    let c0: i64 = __byte_load(p, 0)
    let c1: i64 = __byte_load(p, 1)
    let c2: i64 = __byte_load(p, 2)
    if c0 == 65 {
        if c1 == 66 {
            if c2 == 67 {
                print_pass(name)
                return
            }
        }
    }
    print_fail(name)
}

fn test_spill_arith() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 115)
    __byte_store(name, 1, 112)
    __byte_store(name, 2, 105)
    __byte_store(name, 3, 108)
    __byte_store(name, 4, 108)
    __byte_store(name, 5, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let g: i64 = 6144
    let h: i64 = 20
    let sum: i64 = a + b + c + d + e + f + g + h
    let product: i64 = a * c
    let diff: i64 = e - d
    let combined: i64 = sum + product + diff
    if sum == 270655 {
        if product == 12288 {
            if diff == 261632 {
                if combined == 544575 {
                    print_pass(name)
                    return
                }
            }
        }
    }
    print_fail(name)
}

fn helper_malloc_ret(size: i64) (r: i64) {
    let p: i64 = __malloc(size)
    __mem_store(p, 42)
    mut r = p
}

fn test_call_spilled_ret() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 99)
    __byte_store(name, 1, 97)
    __byte_store(name, 2, 108)
    __byte_store(name, 3, 108)
    __byte_store(name, 4, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let g: i64 = 6144
    let p: i64 = helper_malloc_ret(64)
    let v: i64 = __mem_load(p)
    let s: i64 = a + b + c + d + e + f + g
    if v == 42 {
        if s == 270635 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}

fn test_store_both_spilled() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 115)
    __byte_store(name, 1, 116)
    __byte_store(name, 2, 111)
    __byte_store(name, 3, 114)
    __byte_store(name, 4, 101)
    __byte_store(name, 5, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let g: i64 = 6144
    let h: i64 = 20
    let p: i64 = __malloc(8)
    let val: i64 = a + b + c + d + e + f + g + h
    __mem_store(p, val)
    let loaded: i64 = __mem_load(p)
    if loaded == 270655 {
        print_pass(name)
    }
    else {
        print_fail(name)
    }
}

fn test_cmp_both_spilled() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 99)
    __byte_store(name, 1, 109)
    __byte_store(name, 2, 112)
    __byte_store(name, 3, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let g: i64 = 6144
    let h: i64 = 20
    let result: i64 = 0
    if h < a {
        mut result = 1
    }
    if result == 1 {
        if a < e {
            if d < g {
                print_pass(name)
                return
            }
        }
    }
    print_fail(name)
}

fn test_loop_spilled() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 108)
    __byte_store(name, 1, 111)
    __byte_store(name, 2, 111)
    __byte_store(name, 3, 112)
    __byte_store(name, 4, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let g: i64 = 6144
    let h: i64 = 20
    let counter_ptr: i64 = __malloc(8)
    __mem_store(counter_ptr, 0)
    let target: i64 = a + b + c + d
    let iterations: i64 = 0
    while __mem_load(counter_ptr) < target {
        let cur: i64 = __mem_load(counter_ptr)
        __mem_store(counter_ptr, cur + 1)
        mut iterations = iterations + 1
        if iterations > 10000 {
            __mem_store(counter_ptr, target)
        }
    }
    if iterations == 2091 {
        print_pass(name)
    }
    else {
        print_fail(name)
    }
}

fn test_open_read(path: i64) {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 111)
    __byte_store(name, 1, 112)
    __byte_store(name, 2, 101)
    __byte_store(name, 3, 110)
    __byte_store(name, 4, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let buf: i64 = __malloc(8)
    let n: i64 = sys_read(fd, buf, 8)
    let data_off: i64 = 8 + n
    let s: i64 = a + b + c + d + e + f
    if n == 8 {
        if data_off == 16 {
            if s == 264491 {
                print_pass(name)
                return
            }
        }
    }
    print_fail(name)
}

fn test_st_open_pattern(path: i64) {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 115)
    __byte_store(name, 1, 116)
    __byte_store(name, 2, 95)
    __byte_store(name, 3, 111)
    __byte_store(name, 4, 112)
    __byte_store(name, 5, 101)
    __byte_store(name, 6, 110)
    __byte_store(name, 7, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let g: i64 = 6144
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let hlen_buf: i64 = __malloc(8)
    let nread: i64 = sys_read(fd, hlen_buf, 8)
    if nread != 8 {
        print_fail(name)
        return
    }
    let hlen: i64 = __mem_load(hlen_buf)
    if hlen > 100000000 {
        print_fail(name)
        return
    }
    let header: i64 = __malloc(hlen + 1)
    let total_ptr: i64 = __malloc(8)
    __mem_store(total_ptr, 0)
    while __mem_load(total_ptr) < hlen {
        let cur: i64 = __mem_load(total_ptr)
        let remaining: i64 = hlen - cur
        let n: i64 = sys_read(fd, header + cur, remaining)
        if n <= 0 {
            __mem_store(total_ptr, hlen)
        }
        else {
            let prev: i64 = __mem_load(total_ptr)
            __mem_store(total_ptr, prev + n)
        }
    }
    let data_off: i64 = 8 + hlen
    let checksum: i64 = a + b + c + d + e + f + g
    if data_off > 8 {
        if hlen > 0 {
            if checksum == 270635 {
                print_pass(name)
                return
            }
        }
    }
    print_fail(name)
}

fn test_multi_syscall(path: i64) {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 109)
    __byte_store(name, 1, 117)
    __byte_store(name, 2, 108)
    __byte_store(name, 3, 116)
    __byte_store(name, 4, 105)
    __byte_store(name, 5, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let buf1: i64 = __malloc(8)
    let n1: i64 = sys_read(fd, buf1, 8)
    let buf2: i64 = __malloc(8)
    let n2: i64 = sys_read(fd, buf2, 8)
    let s1: i64 = a + b + c + d + e + f
    if n1 == 8 {
        if n2 == 8 {
            if s1 == 264491 {
                print_pass(name)
                return
            }
        }
    }
    print_fail(name)
}

fn test_lseek_read(path: i64) {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 108)
    __byte_store(name, 1, 115)
    __byte_store(name, 2, 101)
    __byte_store(name, 3, 101)
    __byte_store(name, 4, 107)
    __byte_store(name, 5, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let g: i64 = 6144
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let pos: i64 = sys_lseek(fd, 0, 1)
    let buf: i64 = __malloc(8)
    let n: i64 = sys_read(fd, buf, 8)
    let pos2: i64 = sys_lseek(fd, 0, 1)
    let s: i64 = a + b + c + d + e + f + g
    if pos == 0 {
        if n == 8 {
            if pos2 == 8 {
                if s == 270635 {
                    print_pass(name)
                    return
                }
            }
        }
    }
    print_fail(name)
}

fn main(argc: i32, argv: i64) (r: i32) {
    let hdr: i64 = __malloc(16)
    __byte_store(hdr, 0, 83)
    __byte_store(hdr, 1, 89)
    __byte_store(hdr, 2, 83)
    __byte_store(hdr, 3, 67)
    __byte_store(hdr, 4, 65)
    __byte_store(hdr, 5, 76)
    __byte_store(hdr, 6, 76)
    __byte_store(hdr, 7, 32)
    __byte_store(hdr, 8, 84)
    __byte_store(hdr, 9, 69)
    __byte_store(hdr, 10, 83)
    __byte_store(hdr, 11, 84)
    __byte_store(hdr, 12, 83)
    __byte_store(hdr, 13, 10)
    __byte_store(hdr, 14, 0)
    print_str(hdr)

    test_write()
    test_mem_roundtrip()
    test_byte_roundtrip()
    test_spill_arith()
    test_call_spilled_ret()
    test_store_both_spilled()
    test_cmp_both_spilled()
    test_loop_spilled()

    if argc >= 2 {
        let mp: i64 = __mem_load(argv + 8)
        test_open_read(mp)
        test_st_open_pattern(mp)
        test_multi_syscall(mp)
        test_lseek_read(mp)
    }

    let sep: i64 = __malloc(4)
    __byte_store(sep, 0, 45)
    __byte_store(sep, 1, 45)
    __byte_store(sep, 2, 45)
    __byte_store(sep, 3, 0)
    print_str(sep)
    print_nl()
    let pass_label: i64 = __malloc(8)
    __byte_store(pass_label, 0, 80)
    __byte_store(pass_label, 1, 97)
    __byte_store(pass_label, 2, 115)
    __byte_store(pass_label, 3, 115)
    __byte_store(pass_label, 4, 58)
    __byte_store(pass_label, 5, 32)
    __byte_store(pass_label, 6, 0)
    print_str(pass_label)
    print_int(g_pass_count)
    print_nl()
    let fail_label: i64 = __malloc(8)
    __byte_store(fail_label, 0, 70)
    __byte_store(fail_label, 1, 97)
    __byte_store(fail_label, 2, 105)
    __byte_store(fail_label, 3, 108)
    __byte_store(fail_label, 4, 58)
    __byte_store(fail_label, 5, 32)
    __byte_store(fail_label, 6, 0)
    print_str(fail_label)
    print_int(g_fail_count)
    print_nl()

    if g_fail_count == 0 {
        let allpass: i64 = __malloc(16)
        __byte_store(allpass, 0, 65)
        __byte_store(allpass, 1, 76)
        __byte_store(allpass, 2, 76)
        __byte_store(allpass, 3, 32)
        __byte_store(allpass, 4, 80)
        __byte_store(allpass, 5, 65)
        __byte_store(allpass, 6, 83)
        __byte_store(allpass, 7, 83)
        __byte_store(allpass, 8, 0)
        print_str(allpass)
        print_nl()
    }

    mut r = 0
}
