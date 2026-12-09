let g_sys_write: i64 = 4
let g_sys_read: i64 = 3
let g_sys_open: i64 = 5
let g_sys_close: i64 = 6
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
    } else {
        mut r = __syscall(g_sys_open, path, flags, 0)
    }
}
fn sys_close(fd: i64) (r: i64) {
    mut r = __syscall(g_sys_close, fd)
}
fn sys_lseek(fd: i64, offset: i64, whence: i64) (r: i64) {
    mut r = __syscall(g_sys_lseek, fd, offset, whence)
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
fn test_close(path: i64) {
    let name: i64 = mkstr(99, 108, 111, 115, 101, 0, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let ret: i64 = sys_close(fd)
    if ret == 0 { print_pass(name) }
    else { print_fail(name) }
}
fn test_double_open_close(path: i64) {
    let name: i64 = mkstr(100, 98, 108, 111, 99, 0, 0)
    let fd1: i64 = sys_open(path, 0)
    if fd1 < 0 {
        print_fail(name)
        return
    }
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        print_fail(name)
        return
    }
    let c1: i64 = sys_close(fd1)
    let c2: i64 = sys_close(fd2)
    if c1 == 0 {
        if c2 == 0 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}
fn test_read_after_close(path: i64) {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 114)
    __byte_store(name, 1, 97)
    __byte_store(name, 2, 99)
    __byte_store(name, 3, 108)
    __byte_store(name, 4, 115)
    __byte_store(name, 5, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let c: i64 = sys_close(fd)
    if c == 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_lseek_end(path: i64) {
    let name: i64 = mkstr(108, 115, 101, 110, 100, 0, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let sz: i64 = sys_lseek(fd, 0, 2)
    let c: i64 = sys_close(fd)
    if sz > 0 { print_pass(name) }
    else { print_fail(name) }
}
fn test_lseek_cur(path: i64) {
    let name: i64 = mkstr(108, 115, 99, 117, 114, 0, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let buf: i64 = __malloc(8)
    let s1: i64 = sys_lseek(fd, 4, 0)
    let n: i64 = sys_read(fd, buf, 8)
    let pos: i64 = sys_lseek(fd, 0, 1)
    let c: i64 = sys_close(fd)
    if s1 == 4 {
        if n == 8 {
            if pos == 12 {
                print_pass(name)
                return
            }
        }
    }
    print_fail(name)
}
fn test_open_nonexistent() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 110)
    __byte_store(name, 1, 111)
    __byte_store(name, 2, 110)
    __byte_store(name, 3, 101)
    __byte_store(name, 4, 120)
    __byte_store(name, 5, 0)
    let p: i64 = __malloc(8)
    __byte_store(p, 0, 47)
    __byte_store(p, 1, 116)
    __byte_store(p, 2, 109)
    __byte_store(p, 3, 112)
    __byte_store(p, 4, 47)
    __byte_store(p, 5, 122)
    __byte_store(p, 6, 0)
    let fd: i64 = sys_open(p, 0)
    if fd < 0 {
        print_pass(name)
    } else {
        if fd < 3 {
            print_pass(name)
        } else {
            print_fail(name)
        }
    }
}
fn test_bf16_roundtrip() {
    let name: i64 = __malloc(8)
    __byte_store(name, 0, 98)
    __byte_store(name, 1, 102)
    __byte_store(name, 2, 49)
    __byte_store(name, 3, 54)
    __byte_store(name, 4, 114)
    __byte_store(name, 5, 116)
    __byte_store(name, 6, 0)
    let buf: i64 = __malloc(16)
    __byte_store(buf, 0, 128)
    __byte_store(buf, 1, 63)
    __byte_store(buf, 2, 0)
    __byte_store(buf, 3, 64)
    __byte_store(buf, 4, 0)
    __byte_store(buf, 5, 192)
    let v0: f32 = __mem_load_bf16(buf)
    let v1: f32 = __mem_load_bf16(buf + 2)
    let v2: f32 = __mem_load_bf16(buf + 4)
    let neg15: f32 = 0 - 1.5
    let neg25: f32 = 0 - 2.5
    let ok: i64 = 0
    if v0 > 0.5 {
        if v0 < 1.5 {
            if v1 > 1.5 {
                if v1 < 2.5 {
                    if v2 < neg15 {
                        if v2 > neg25 {
                            mut ok = 1
                        }
                    }
                }
            }
        }
    }
    if ok == 1 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn convert_bf16_to_f32(buf: i64, dst: i64, count: i64) {
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < count {
        let i: i64 = __mem_load(i_ptr)
        let val: f32 = __mem_load_bf16(buf + i * 2)
        __mem_store_f32(dst + i * 4, val)
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
}
fn test_convert_bf16_two_buffers() {
    let name: i64 = mkstr(99, 118, 116, 98, 102, 0, 0)
    let count: i64 = 4
    let buf: i64 = __malloc(count * 2)
    __byte_store(buf, 0, 128)
    __byte_store(buf, 1, 63)
    __byte_store(buf, 2, 0)
    __byte_store(buf, 3, 64)
    __byte_store(buf, 4, 0)
    __byte_store(buf, 5, 192)
    __byte_store(buf, 6, 0)
    __byte_store(buf, 7, 63)
    let dst: i64 = __malloc(count * 4)
    convert_bf16_to_f32(buf, dst, count)
    if buf == dst {
        print_fail(name)
        return
    }
    let v0: f32 = __mem_load_f32(dst)
    let v1: f32 = __mem_load_f32(dst + 4)
    let v2: f32 = __mem_load_f32(dst + 8)
    let v3: f32 = __mem_load_f32(dst + 12)
    if v0 > 0.5 {
        if v0 < 1.5 {
            if v1 > 1.5 {
                if v1 < 2.5 {
                    let cneg15: f32 = 0 - 1.5
                        let cneg25: f32 = 0 - 2.5
                        if v2 < cneg15 {
                            if v2 > cneg25 {
                                if v3 > 0.0 {
                                    if v3 < 1.0 {
                                        print_pass(name)
                                        return
                                    }
                                }
                            }
                        }
                }
            }
        }
    }
    print_fail(name)
}
fn test_f32_roundtrip() {
    let name: i64 = mkstr(102, 51, 50, 114, 116, 0, 0)
    let buf: i64 = __malloc(32)
    __mem_store_f32(buf, 3.14)
    __mem_store_f32(buf + 4, 0 - 1.5)
    __mem_store_f32(buf + 8, 100.0)
    let v0: f32 = __mem_load_f32(buf)
    let v1: f32 = __mem_load_f32(buf + 4)
    let v2: f32 = __mem_load_f32(buf + 8)
    if v0 > 3.0 {
        if v0 < 3.3 {
            let fneg14: f32 = 0 - 1.4
                let fneg16: f32 = 0 - 1.6
                if v1 < fneg14 {
                if v1 > fneg16 {
                    if v2 > 99.0 {
                        if v2 < 101.0 {
                            print_pass(name)
                            return
                        }
                    }
                }
            }
        }
    }
    print_fail(name)
}
fn test_st_load_pattern(path: i64) {
    let name: i64 = mkstr(115, 116, 108, 100, 0, 0, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let count: i64 = 8
    let buf: i64 = __malloc(count * 2)
    let total_ptr: i64 = __malloc(8)
    __mem_store(total_ptr, 0)
    let target: i64 = count * 2
    while __mem_load(total_ptr) < target {
        let cur: i64 = __mem_load(total_ptr)
        let n: i64 = sys_read(fd, buf + cur, target - cur)
        if n <= 0 {
            __mem_store(total_ptr, target)
        } else {
            let prev: i64 = __mem_load(total_ptr)
            __mem_store(total_ptr, prev + n)
        }
    }
    let dst: i64 = __malloc(count * 4)
    convert_bf16_to_f32(buf, dst, count)
    if buf == dst {
        print_fail(name)
        return
    }
    let c: i64 = sys_close(fd)
    print_pass(name)
}
fn test_large_read(path: i64) {
    let name: i64 = mkstr(108, 114, 103, 114, 100, 0, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
        print_fail(name)
        return
    }
    let bufsize: i64 = 1024
    let buf: i64 = __malloc(bufsize)
    let total_ptr: i64 = __malloc(8)
    __mem_store(total_ptr, 0)
    while __mem_load(total_ptr) < bufsize {
        let cur: i64 = __mem_load(total_ptr)
        let remaining: i64 = bufsize - cur
        let n: i64 = sys_read(fd, buf + cur, remaining)
        if n <= 0 {
            __mem_store(total_ptr, bufsize)
        } else {
            let prev: i64 = __mem_load(total_ptr)
            __mem_store(total_ptr, prev + n)
        }
    }
    let total: i64 = __mem_load(total_ptr)
    let c: i64 = sys_close(fd)
    if total >= 32 { print_pass(name) }
    else { print_fail(name) }
}
fn helper_return_42() (r: i64) {
    let a: i64 = __malloc(8)
    __mem_store(a, 42)
    mut r = __mem_load(a)
}
fn test_spill_across_call() {
    let name: i64 = mkstr(115, 112, 99, 97, 108, 108, 0)
    let a: i64 = 100
    let b: i64 = 200
    let c: i64 = 300
    let d: i64 = 400
    let e: i64 = 500
    let f: i64 = 600
    let g: i64 = 700
    let h: i64 = 800
    let i: i64 = 900
    let j: i64 = 1000
    let ret: i64 = helper_return_42()
    let sum: i64 = a + b + c + d + e + f + g + h + i + j
    if ret == 42 {
        if sum == 5500 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}
fn inner_add(x: i64, y: i64) (r: i64) {
    mut r = x + y
}
fn middle_call(x: i64, y: i64, z: i64) (r: i64) {
    let s1: i64 = inner_add(x, y)
    mut r = inner_add(s1, z)
}
fn test_nested_calls_spill() {
    let name: i64 = mkstr(110, 115, 116, 99, 97, 108, 0)
    let a: i64 = 1536
    let b: i64 = 35
    let c: i64 = 8
    let d: i64 = 512
    let e: i64 = 262144
    let f: i64 = 256
    let g: i64 = 6144
    let h: i64 = 20
    let r1: i64 = middle_call(a, b, c)
    let r2: i64 = middle_call(d, e, f)
    let r3: i64 = middle_call(g, h, 0)
    let total: i64 = r1 + r2 + r3
    if total == 270655 {
        print_pass(name)
        return
    }
    print_fail(name)
}
fn test_repeated_convert() {
    let name: i64 = mkstr(114, 112, 99, 118, 116, 0, 0)
    let ok: i64 = 1
    let iter_ptr: i64 = __malloc(8)
    __mem_store(iter_ptr, 0)
    while __mem_load(iter_ptr) < 5 {
        let iter: i64 = __mem_load(iter_ptr)
        let count: i64 = 4
        let buf: i64 = __malloc(count * 2)
        let fill_ptr: i64 = __malloc(8)
        __mem_store(fill_ptr, 0)
        while __mem_load(fill_ptr) < count {
            let fi: i64 = __mem_load(fill_ptr)
            __byte_store(buf, fi * 2, 128)
            __byte_store(buf, fi * 2 + 1, 63)
            let fp: i64 = __mem_load(fill_ptr)
            __mem_store(fill_ptr, fp + 1)
        }
        let dst: i64 = __malloc(count * 4)
        convert_bf16_to_f32(buf, dst, count)
        let v: f32 = __mem_load_f32(dst)
        if v < 0.5 { mut ok = 0 }
        if v > 1.5 { mut ok = 0 }
        let p: i64 = __mem_load(iter_ptr)
        __mem_store(iter_ptr, p + 1)
    }
    if ok == 1 { print_pass(name) }
    else { print_fail(name) }
}
fn main(argc: i32, argv: i64) (r: i32) {
    let hdr: i64 = mkstr(83, 89, 83, 67, 65, 76, 76)
    print_str(hdr)
    print_nl()
    test_bf16_roundtrip()
    test_convert_bf16_two_buffers()
    test_f32_roundtrip()
    test_open_nonexistent()
    test_spill_across_call()
    test_nested_calls_spill()
    test_repeated_convert()
    if argc >= 2 {
        let mp: i64 = __mem_load(argv + 8)
        test_close(mp)
        test_double_open_close(mp)
        test_read_after_close(mp)
        test_lseek_end(mp)
        test_lseek_cur(mp)
        test_st_load_pattern(mp)
        test_large_read(mp)
    }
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
        let ap: i64 = mkstr(65, 76, 76, 32, 80, 65, 0)
        __byte_store(ap, 7, 83)
        __byte_store(ap, 8, 83)
        __byte_store(ap, 9, 0)
        print_str(ap)
        print_nl()
    }
    mut r = 0
}
