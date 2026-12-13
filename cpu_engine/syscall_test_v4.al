// syscall_test_v4.al - Comprehensive system call and intrinsic test suite
// Cross-platform: auto-detects syscall numbers at runtime

let g_sys_write: i64 = 4
let g_sys_read: i64 = 3
let g_sys_open: i64 = 5
let g_sys_close: i64 = 6
let g_sys_lseek: i64 = 199
let g_sys_unlink: i64 = 10
let g_is_linux: i64 = 0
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
fn sys_open_write(path: i64, flags: i64, mode: i64) (r: i64) {
    if g_sys_open == 56 {
        mut r = __syscall(g_sys_open, 0 - 100, path, flags, mode)
    } else {
        mut r = __syscall(g_sys_open, path, flags, mode)
    }
}
fn sys_close(fd: i64) (r: i64) {
    mut r = __syscall(g_sys_close, fd)
}
fn sys_lseek(fd: i64, offset: i64, whence: i64) (r: i64) {
    mut r = __syscall(g_sys_lseek, fd, offset, whence)
}
fn sys_unlink(path: i64) (r: i64) {
    mut r = __syscall(g_sys_unlink, path)
}

fn detect_platform() {
    let devnull: i64 = __malloc(16)
    __byte_store(devnull, 0, 47)
    __byte_store(devnull, 1, 100)
    __byte_store(devnull, 2, 101)
    __byte_store(devnull, 3, 118)
    __byte_store(devnull, 4, 47)
    __byte_store(devnull, 5, 110)
    __byte_store(devnull, 6, 117)
    __byte_store(devnull, 7, 108)
    __byte_store(devnull, 8, 108)
    __byte_store(devnull, 9, 0)
    let macos_fd: i64 = __syscall(5, devnull, 0, 0)
    if macos_fd >= 0 {
        let c: i64 = sys_close(macos_fd)
        mut g_is_linux = 0
    } else {
        mut g_is_linux = 1
        let linux_fd: i64 = __syscall(2, devnull, 0, 0)
        if linux_fd >= 0 {
            let c2: i64 = __syscall(3, linux_fd)
            mut g_sys_write = 1
            mut g_sys_read = 0
            mut g_sys_open = 2
            mut g_sys_close = 3
            mut g_sys_lseek = 8
            mut g_sys_unlink = 87
        } else {
            mut g_sys_write = 64
            mut g_sys_read = 63
            mut g_sys_open = 56
            mut g_sys_close = 57
            mut g_sys_lseek = 8
            mut g_sys_unlink = 35
        }
    }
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

fn get_create_flags() (r: i64) {
    if g_is_linux == 1 {
        mut r = 577
    } else {
        mut r = 1537
    }
}

fn test_file_roundtrip() {
    let name: i64 = mkstr(102, 105, 108, 101, 114, 116, 0)
    let path: i64 = __malloc(24)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 116)
    __byte_store(path, 2, 109)
    __byte_store(path, 3, 112)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 97)
    __byte_store(path, 6, 108)
    __byte_store(path, 7, 118)
    __byte_store(path, 8, 52)
    __byte_store(path, 9, 46)
    __byte_store(path, 10, 100)
    __byte_store(path, 11, 97)
    __byte_store(path, 12, 116)
    __byte_store(path, 13, 0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 {
        print_fail(name)
        return
    }
    let wbuf: i64 = __malloc(32)
    __byte_store(wbuf, 0, 72)
    __byte_store(wbuf, 1, 69)
    __byte_store(wbuf, 2, 76)
    __byte_store(wbuf, 3, 76)
    __byte_store(wbuf, 4, 79)
    __mem_store(wbuf + 8, 1234567890)
    __mem_store(wbuf + 16, 0 - 42)
    let wret: i64 = sys_write(fd, wbuf, 24)
    let c1: i64 = sys_close(fd)
    if wret != 24 {
        print_fail(name)
        return
    }
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(32)
    let rret: i64 = sys_read(fd2, rbuf, 32)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if rret != 24 {
        print_fail(name)
        return
    }
    let b0: i64 = __byte_load(rbuf, 0)
    let b4: i64 = __byte_load(rbuf, 4)
    let v1: i64 = __mem_load(rbuf + 8)
    let v2: i64 = __mem_load(rbuf + 16)
    if b0 == 72 {
        if b4 == 79 {
            if v1 == 1234567890 {
                if v2 == 0 - 42 {
                    print_pass(name)
                    return
                }
            }
        }
    }
    print_fail(name)
}

fn test_lseek_read() {
    let name: i64 = mkstr(108, 115, 101, 107, 114, 100, 0)
    let path: i64 = __malloc(24)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 116)
    __byte_store(path, 2, 109)
    __byte_store(path, 3, 112)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 97)
    __byte_store(path, 6, 108)
    __byte_store(path, 7, 118)
    __byte_store(path, 8, 52)
    __byte_store(path, 9, 115)
    __byte_store(path, 10, 46)
    __byte_store(path, 11, 100)
    __byte_store(path, 12, 97)
    __byte_store(path, 13, 116)
    __byte_store(path, 14, 0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 {
        print_fail(name)
        return
    }
    let wbuf: i64 = __malloc(50)
    let i: i64 = 0
    while i < 50 { __byte_store(wbuf, i, 48 + i); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 50)
    let c1: i64 = sys_close(fd)
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        print_fail(name)
        return
    }
    let sret: i64 = sys_lseek(fd2, 10, 0)
    if sret != 10 {
        let c2: i64 = sys_close(fd2)
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(8)
    let rret: i64 = sys_read(fd2, rbuf, 5)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if rret != 5 {
        print_fail(name)
        return
    }
    let b0: i64 = __byte_load(rbuf, 0)
    let b4: i64 = __byte_load(rbuf, 4)
    if b0 == 58 {
        if b4 == 62 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}

fn test_lseek_end() {
    let name: i64 = mkstr(108, 115, 101, 107, 101, 110, 100)
    let path: i64 = __malloc(24)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 116)
    __byte_store(path, 2, 109)
    __byte_store(path, 3, 112)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 97)
    __byte_store(path, 6, 108)
    __byte_store(path, 7, 118)
    __byte_store(path, 8, 52)
    __byte_store(path, 9, 101)
    __byte_store(path, 10, 46)
    __byte_store(path, 11, 100)
    __byte_store(path, 12, 97)
    __byte_store(path, 13, 116)
    __byte_store(path, 14, 0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 {
        print_fail(name)
        return
    }
    let wbuf: i64 = __malloc(8)
    __byte_store(wbuf, 0, 65)
    __byte_store(wbuf, 1, 66)
    __byte_store(wbuf, 2, 67)
    __byte_store(wbuf, 3, 68)
    let wret: i64 = sys_write(fd, wbuf, 4)
    let c1: i64 = sys_close(fd)
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        print_fail(name)
        return
    }
    let sret: i64 = sys_lseek(fd2, 0 - 2, 2)
    if sret != 2 {
        let c2: i64 = sys_close(fd2)
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(4)
    let rret: i64 = sys_read(fd2, rbuf, 2)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if rret != 2 {
        print_fail(name)
        return
    }
    let b0: i64 = __byte_load(rbuf, 0)
    let b1: i64 = __byte_load(rbuf, 1)
    if b0 == 67 {
        if b1 == 68 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}

fn test_multi_fd() {
    let name: i64 = mkstr(109, 117, 108, 116, 105, 102, 0)
    let p1: i64 = __malloc(24)
    __byte_store(p1, 0, 47)
    __byte_store(p1, 1, 116)
    __byte_store(p1, 2, 109)
    __byte_store(p1, 3, 112)
    __byte_store(p1, 4, 47)
    __byte_store(p1, 5, 97)
    __byte_store(p1, 6, 49)
    __byte_store(p1, 7, 46)
    __byte_store(p1, 8, 100)
    __byte_store(p1, 9, 97)
    __byte_store(p1, 10, 116)
    __byte_store(p1, 11, 0)
    let p2: i64 = __malloc(24)
    __byte_store(p2, 0, 47)
    __byte_store(p2, 1, 116)
    __byte_store(p2, 2, 109)
    __byte_store(p2, 3, 112)
    __byte_store(p2, 4, 47)
    __byte_store(p2, 5, 97)
    __byte_store(p2, 6, 50)
    __byte_store(p2, 7, 46)
    __byte_store(p2, 8, 100)
    __byte_store(p2, 9, 97)
    __byte_store(p2, 10, 116)
    __byte_store(p2, 11, 0)
    let cf: i64 = get_create_flags()
    let fd1: i64 = sys_open_write(p1, cf, 420)
    let fd2: i64 = sys_open_write(p2, cf, 420)
    if fd1 < 0 {
        print_fail(name)
        return
    }
    if fd2 < 0 {
        let c: i64 = sys_close(fd1)
        print_fail(name)
        return
    }
    let b1: i64 = __malloc(8)
    __byte_store(b1, 0, 65)
    let b2: i64 = __malloc(8)
    __byte_store(b2, 0, 66)
    let w1: i64 = sys_write(fd1, b1, 1)
    let w2: i64 = sys_write(fd2, b2, 1)
    let c1: i64 = sys_close(fd1)
    let c2: i64 = sys_close(fd2)
    let fd3: i64 = sys_open(p1, 0)
    let fd4: i64 = sys_open(p2, 0)
    let r1: i64 = __malloc(4)
    let r2: i64 = __malloc(4)
    let rd1: i64 = sys_read(fd3, r1, 1)
    let rd2: i64 = sys_read(fd4, r2, 1)
    let c3: i64 = sys_close(fd3)
    let c4: i64 = sys_close(fd4)
    let u1: i64 = sys_unlink(p1)
    let u2: i64 = sys_unlink(p2)
    let v1: i64 = __byte_load(r1, 0)
    let v2: i64 = __byte_load(r2, 0)
    if v1 == 65 {
        if v2 == 66 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}

fn test_str_eq_match() {
    let name: i64 = mkstr(101, 113, 109, 97, 116, 99, 0)
    let s1: i64 = mkstr(104, 101, 108, 108, 111, 0, 0)
    let s2: i64 = mkstr(104, 101, 108, 108, 111, 0, 0)
    if __str_eq(s1, s2) == 1 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_str_eq_nomatch() {
    let name: i64 = mkstr(101, 113, 110, 111, 110, 0, 0)
    let s1: i64 = mkstr(104, 101, 108, 108, 111, 0, 0)
    let s2: i64 = mkstr(104, 101, 108, 112, 111, 0, 0)
    if __str_eq(s1, s2) == 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_str_eq_empty() {
    let name: i64 = mkstr(101, 113, 101, 109, 112, 116, 0)
    let s1: i64 = __malloc(2)
    __byte_store(s1, 0, 0)
    let s2: i64 = __malloc(2)
    __byte_store(s2, 0, 0)
    if __str_eq(s1, s2) == 1 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_str_eq_diff_len() {
    let name: i64 = mkstr(101, 113, 100, 108, 101, 110, 0)
    let s1: i64 = mkstr(104, 101, 108, 108, 111, 0, 0)
    let s2: i64 = mkstr(104, 101, 108, 0, 0, 0, 0)
    if __str_eq(s1, s2) == 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_str_copy() {
    let name: i64 = mkstr(99, 111, 112, 121, 115, 116, 0)
    let src: i64 = mkstr(119, 111, 114, 108, 100, 0, 0)
    let dst: i64 = __malloc(8)
    __byte_store(dst, 0, 88)
    __byte_store(dst, 1, 88)
    __byte_store(dst, 2, 88)
    __str_copy(dst, src)
    let b0: i64 = __byte_load(dst, 0)
    let b4: i64 = __byte_load(dst, 4)
    let b5: i64 = __byte_load(dst, 5)
    if b0 == 119 {
        if b4 == 100 {
            if b5 == 0 {
                print_pass(name)
                return
            }
        }
    }
    print_fail(name)
}

fn test_bf16_load_known() {
    let name: i64 = mkstr(98, 102, 49, 54, 108, 100, 0)
    let buf: i64 = __malloc(8)
    __byte_store(buf, 0, 128)
    __byte_store(buf, 1, 63)
    let val: f32 = __mem_load_bf16(buf)
    if val * 10000.0 == 10000.0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_bf16_load_neg() {
    let name: i64 = mkstr(98, 102, 110, 101, 103, 0, 0)
    let buf: i64 = __malloc(8)
    __byte_store(buf, 0, 128)
    __byte_store(buf, 1, 191)
    let val: f32 = __mem_load_bf16(buf)
    if val * 10000.0 == 0 - 10000 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_bf16_load_zero() {
    let name: i64 = mkstr(98, 102, 122, 101, 114, 111, 0)
    let buf: i64 = __malloc(8)
    __byte_store(buf, 0, 0)
    __byte_store(buf, 1, 0)
    let val: f32 = __mem_load_bf16(buf)
    if val == 0.0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_bf16_store_f32() {
    let name: i64 = mkstr(98, 102, 115, 102, 51, 50, 0)
    let buf: i64 = __malloc(8)
    __store_bf16(buf, 3.5)
    // a bf16 is 2 bytes in memory: it is read back with __mem_load_bf16
    let val: f32 = __mem_load_bf16(buf)
    if val * 1000.0 == 3500.0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn test_f32_neg_zero() {
    let name: i64 = mkstr(102, 110, 122, 101, 114, 111, 0)
    let buf: i64 = __malloc(8)
    __mem_store_f32(buf, 0.0 - 0.0)
    let val: f32 = __mem_load_f32(buf)
    if val == 0.0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_f32_large() {
    let name: i64 = mkstr(102, 108, 97, 114, 103, 101, 0)
    let buf: i64 = __malloc(8)
    __mem_store_f32(buf, 1000000.0)
    let val: f32 = __mem_load_f32(buf)
    if val / 1000.0 == 1000.0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_f32_tiny() {
    let name: i64 = mkstr(102, 116, 105, 110, 121, 0, 0)
    let buf: i64 = __malloc(8)
    __mem_store_f32(buf, 0.001)
    let val: f32 = __mem_load_f32(buf)
    if val * 1000.0 == 1.0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_f32_array() {
    let name: i64 = mkstr(102, 97, 114, 114, 97, 121, 0)
    let buf: i64 = __malloc(32)
    __mem_store_f32(buf, 1.0)
    __mem_store_f32(buf + 4, 2.0)
    __mem_store_f32(buf + 8, 3.0)
    __mem_store_f32(buf + 12, 4.0)
    let s0: f32 = __mem_load_f32(buf)
    let s1: f32 = __mem_load_f32(buf + 4)
    let s2: f32 = __mem_load_f32(buf + 8)
    let s3: f32 = __mem_load_f32(buf + 12)
    let sum: f32 = s0 + s1 + s2 + s3
    if sum * 100.0 == 1000.0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn test_large_alloc() {
    let name: i64 = mkstr(108, 97, 114, 103, 101, 97, 0)
    let p: i64 = __malloc(1048576)
    if p == 0 {
        print_fail(name)
        return
    }
    __mem_store(p, 42)
    __mem_store(p + 1048570, 99)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 1048570)
    __free(p)
    if v0 == 42 {
        if v1 == 99 {
            print_pass(name)
            return
        }
    }
    print_fail(name)
}
fn test_byte_all_values() {
    let name: i64 = mkstr(98, 121, 116, 101, 97, 108, 0)
    let buf: i64 = __malloc(256)
    let i: i64 = 0
    while i < 256 { __byte_store(buf, i, i); mut i = i + 1 }
    let ok: i64 = 1
    let j: i64 = 0
    while j < 256 {
        if __byte_load(buf, j) != j {
            mut ok = 0
        }
        mut j = j + 1
    }
    __free(buf)
    if ok == 1 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_mem64_edges() {
    let name: i64 = mkstr(109, 54, 52, 101, 100, 103, 0)
    let p: i64 = __malloc(64)
    __mem_store(p, 0)
    __mem_store(p + 8, 1)
    __mem_store(p + 16, 0 - 1)
    __mem_store(p + 24, 9223372036854775807)
    __mem_store(p + 32, 0 - 9223372036854775808)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 8)
    let v2: i64 = __mem_load(p + 16)
    let v3: i64 = __mem_load(p + 24)
    let v4: i64 = __mem_load(p + 32)
    __free(p)
    if v0 == 0 {
        if v1 == 1 {
            if v2 == 0 - 1 {
                if v3 == 9223372036854775807 {
                    if v4 == 0 - 9223372036854775808 {
                        print_pass(name)
                        return
                    }
                }
            }
        }
    }
    print_fail(name)
}
fn test_alloca_sizes() {
    let name: i64 = mkstr(97, 108, 108, 111, 99, 115, 0)
    let p1: i64 = __alloca(8)
    let p2: i64 = __alloca(128)
    let p3: i64 = __alloca(1024)
    __mem_store(p1, 11)
    __mem_store(p2, 22)
    __mem_store(p3, 33)
    if __mem_load(p1) == 11 {
        if __mem_load(p2) == 22 {
            if __mem_load(p3) == 33 {
                print_pass(name)
                return
            }
        }
    }
    print_fail(name)
}

fn test_read_invalid_fd() {
    let name: i64 = mkstr(114, 100, 105, 110, 118, 97, 0)
    let buf: i64 = __malloc(8)
    if sys_read(999, buf, 1) < 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_write_invalid_fd() {
    let name: i64 = mkstr(119, 114, 105, 110, 118, 97, 0)
    let buf: i64 = __malloc(8)
    __byte_store(buf, 0, 65)
    if sys_write(999, buf, 1) < 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_open_nonexistent() {
    let name: i64 = mkstr(111, 112, 110, 111, 110, 101, 0)
    let path: i64 = __malloc(40)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 116)
    __byte_store(path, 2, 109)
    __byte_store(path, 3, 112)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 110)
    __byte_store(path, 6, 111)
    __byte_store(path, 7, 110)
    __byte_store(path, 8, 101)
    __byte_store(path, 9, 120)
    __byte_store(path, 10, 105)
    __byte_store(path, 11, 115)
    __byte_store(path, 12, 116)
    __byte_store(path, 13, 101)
    __byte_store(path, 14, 110)
    __byte_store(path, 15, 116)
    __byte_store(path, 16, 0)
    if sys_open(path, 0) < 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_close_invalid() {
    let name: i64 = mkstr(99, 108, 105, 110, 118, 97, 0)
    if sys_close(999) < 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn test_stdout_write() {
    let name: i64 = mkstr(115, 116, 100, 111, 117, 116, 0)
    let msg: i64 = __malloc(2)
    __byte_store(msg, 0, 46)
    __byte_store(msg, 1, 0)
    if sys_write(1, msg, 1) == 1 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_stderr_write() {
    let name: i64 = mkstr(115, 116, 100, 101, 114, 114, 0)
    let msg: i64 = __malloc(2)
    __byte_store(msg, 0, 46)
    __byte_store(msg, 1, 0)
    if sys_write(2, msg, 1) == 1 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_zero_write() {
    let name: i64 = mkstr(122, 119, 114, 105, 116, 101, 0)
    let buf: i64 = __malloc(4)
    __byte_store(buf, 0, 65)
    if sys_write(1, buf, 0) == 0 {
        print_pass(name)
    } else {
        print_fail(name)
    }
}

fn main(argc: i32, argv: i64) (r: i32) {
    detect_platform()
    let hdr: i64 = mkstr(83, 89, 83, 86, 52, 0, 0)
    print_str(hdr)
    print_nl()
    let plat: i64 = mkstr(80, 108, 97, 116, 58, 32, 0)
    print_str(plat)
    if g_is_linux == 1 {
        let l: i64 = mkstr(76, 105, 110, 117, 120, 0, 0)
        print_str(l)
    } else {
        let m: i64 = mkstr(109, 97, 99, 79, 83, 0, 0)
        print_str(m)
    }
    print_nl()
    print_nl()

    let s1: i64 = mkstr(70, 105, 108, 101, 32, 73, 0)
    let s1b: i64 = mkstr(47, 79, 58, 0, 0, 0, 0)
    print_str(s1)
    print_str(s1b)
    print_nl()
    test_file_roundtrip()
    test_lseek_read()
    test_lseek_end()
    test_multi_fd()
    print_nl()

    let s2: i64 = mkstr(83, 116, 114, 105, 110, 103, 0)
    print_str(s2)
    print_nl()
    test_str_eq_match()
    test_str_eq_nomatch()
    test_str_eq_empty()
    test_str_eq_diff_len()
    test_str_copy()
    print_nl()

    let s3: i64 = mkstr(98, 102, 49, 54, 32, 109, 0)
    let s3b: i64 = mkstr(101, 109, 58, 0, 0, 0, 0)
    print_str(s3)
    print_str(s3b)
    print_nl()
    test_bf16_load_known()
    test_bf16_load_neg()
    test_bf16_load_zero()
    test_bf16_store_f32()
    print_nl()

    let s4: i64 = mkstr(102, 51, 50, 32, 109, 101, 0)
    let s4b: i64 = mkstr(109, 58, 0, 0, 0, 0, 0)
    print_str(s4)
    print_str(s4b)
    print_nl()
    test_f32_neg_zero()
    test_f32_large()
    test_f32_tiny()
    test_f32_array()
    print_nl()

    let s5: i64 = mkstr(77, 101, 109, 111, 114, 121, 0)
    print_str(s5)
    print_nl()
    test_large_alloc()
    test_byte_all_values()
    test_mem64_edges()
    test_alloca_sizes()
    print_nl()

    let s6: i64 = mkstr(69, 114, 114, 111, 114, 115, 0)
    print_str(s6)
    print_nl()
    test_read_invalid_fd()
    test_write_invalid_fd()
    test_open_nonexistent()
    test_close_invalid()
    print_nl()

    let s7: i64 = mkstr(73, 47, 79, 32, 98, 97, 0)
    let s7b: i64 = mkstr(115, 105, 99, 58, 0, 0, 0)
    print_str(s7)
    print_str(s7b)
    print_nl()
    test_stdout_write()
    test_stderr_write()
    test_zero_write()
    print_nl()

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
        let ap2: i64 = mkstr(83, 0, 0, 0, 0, 0, 0)
        print_str(ap)
        print_str(ap2)
        print_nl()
    }

    mut r = 0
}
