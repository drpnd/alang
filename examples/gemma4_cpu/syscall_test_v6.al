// syscall_test_v6.al - Comprehensive system call and builtin test suite v6
// Covers: raw syscalls, libc file I/O, sockets, non-blocking I/O,
//         memory allocators (region/slab), string utilities, error handling,
//         math builtins, bf16 operations, and sys_read while-loop regression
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

// ===== Raw syscall wrappers =====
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

// ===== Platform detection =====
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

// ===== String helpers =====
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
    if g_is_linux == 1 { mut r = 577 } else { mut r = 1537 }
}
fn mkpath_tmp(suffix: i64) (r: i64) {
    let p: i64 = __malloc(32)
    __byte_store(p, 0, 47)
    __byte_store(p, 1, 116)
    __byte_store(p, 2, 109)
    __byte_store(p, 3, 112)
    __byte_store(p, 4, 47)
    __byte_store(p, 5, 97)
    __byte_store(p, 6, 108)
    __byte_store(p, 7, 118)
    __byte_store(p, 8, 54)
    __byte_store(p, 9, 46)
    __byte_store(p, 10, 100)
    __byte_store(p, 11, 97)
    __byte_store(p, 12, 116)
    __byte_store(p, 13, 0)
    mut r = p
}

// ============================================================
// SECTION 1: File I/O (raw syscalls) - roundtrip, lseek, unlink
// ============================================================
fn test_file_roundtrip() {
    let name: i64 = mkstr(102, 105, 108, 101, 114, 116, 0)
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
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
    if wret != 24 { print_fail(name); return }
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 { print_fail(name); return }
    let rbuf: i64 = __malloc(32)
    let rret: i64 = sys_read(fd2, rbuf, 32)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if rret != 24 { print_fail(name); return }
    let b0: i64 = __byte_load(rbuf, 0)
    let b4: i64 = __byte_load(rbuf, 4)
    let v1: i64 = __mem_load(rbuf + 8)
    let v2: i64 = __mem_load(rbuf + 16)
    if b0 == 72 { if b4 == 79 { if v1 == 1234567890 { if v2 == 0 - 42 {
        print_pass(name)
        return
    }}}}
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
    __byte_store(path, 8, 54)
    __byte_store(path, 9, 115)
    __byte_store(path, 10, 46)
    __byte_store(path, 11, 100)
    __byte_store(path, 12, 97)
    __byte_store(path, 13, 116)
    __byte_store(path, 14, 0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(50)
    let i: i64 = 0
    while i < 50 { __byte_store(wbuf, i, 48 + i); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 50)
    let c1: i64 = sys_close(fd)
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 { print_fail(name); return }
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
    if rret != 5 { print_fail(name); return }
    let b0: i64 = __byte_load(rbuf, 0)
    let b4: i64 = __byte_load(rbuf, 4)
    if b0 == 58 { if b4 == 62 { print_pass(name); return } }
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
    __byte_store(path, 8, 54)
    __byte_store(path, 9, 101)
    __byte_store(path, 10, 46)
    __byte_store(path, 11, 100)
    __byte_store(path, 12, 97)
    __byte_store(path, 13, 116)
    __byte_store(path, 14, 0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(8)
    __byte_store(wbuf, 0, 65)
    __byte_store(wbuf, 1, 66)
    __byte_store(wbuf, 2, 67)
    __byte_store(wbuf, 3, 68)
    let wret: i64 = sys_write(fd, wbuf, 4)
    let c1: i64 = sys_close(fd)
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 { print_fail(name); return }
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
    if rret != 2 { print_fail(name); return }
    let b0: i64 = __byte_load(rbuf, 0)
    let b1: i64 = __byte_load(rbuf, 1)
    if b0 == 67 { if b1 == 68 { print_pass(name); return } }
    print_fail(name)
}

fn test_write_stdout() {
    let name: i64 = mkstr(119, 114, 116, 111, 117, 116, 0)
    let buf: i64 = __malloc(8)
    __byte_store(buf, 0, 79)
    __byte_store(buf, 1, 75)
    __byte_store(buf, 2, 10)
    let ret: i64 = sys_write(1, buf, 3)
    if ret == 3 { print_pass(name) } else { print_fail(name) }
}

// ============================================================
// SECTION 2: Error handling (invalid fd, nonexistent files)
// ============================================================
fn test_read_invalid_fd() {
    let name: i64 = mkstr(114, 100, 105, 110, 118, 97, 0)
    let buf: i64 = __malloc(8)
    let ret: i64 = sys_read(999, buf, 1)
    if ret != 1 { print_pass(name) } else { print_fail(name) }
}
fn test_write_invalid_fd() {
    let name: i64 = mkstr(119, 114, 105, 110, 118, 97, 0)
    let buf: i64 = __malloc(8)
    __byte_store(buf, 0, 65)
    let ret: i64 = sys_write(999, buf, 1)
    if ret != 1 { print_pass(name) } else { print_fail(name) }
}
fn test_close_invalid() {
    let name: i64 = mkstr(99, 108, 105, 110, 118, 97, 0)
    let ret: i64 = sys_close(999)
    if ret != 0 { print_pass(name) } else { print_fail(name) }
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
    let ret: i64 = sys_open(path, 0)
    if g_is_linux == 1 {
        if ret < 0 { print_pass(name) } else { print_fail(name) }
    } else {
        if ret < 0 { print_pass(name) } else {
            if ret < 1024 { print_pass(name) } else { print_fail(name) }
        }
    }
}

// ============================================================
// SECTION 3: libc file I/O (__fopen, __fclose, __fseek, __ftell, __fread, __fwrite)
// ============================================================
fn test_fopen_fclose() {
    let name: i64 = mkstr(102, 111, 112, 101, 110, 99, 0)
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let rfd: i64 = sys_open_write(path, cf, 420)
    if rfd >= 0 { let c: i64 = sys_close(rfd) }
    let mode_w: i64 = __malloc(2)
    __byte_store(mode_w, 0, 119)
    __byte_store(mode_w, 1, 0)
    let fp: i64 = __fopen(path, mode_w)
    if fp == 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let ret: i64 = __fclose(fp)
    if ret == 0 {
        let u: i64 = sys_unlink(path)
        print_pass(name) } else { let u: i64 = sys_unlink(path)
        print_fail(name)
    }
}
fn test_fwrite_fread() {
    let name: i64 = mkstr(102, 119, 114, 116, 114, 116, 0)
    let path: i64 = mkpath_tmp(0)
    let mode_w: i64 = __malloc(2)
    __byte_store(mode_w, 0, 119)
    __byte_store(mode_w, 1, 0)
    let fp: i64 = __fopen(path, mode_w)
    if fp == 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let wbuf: i64 = __malloc(16)
    __byte_store(wbuf, 0, 72)
    __byte_store(wbuf, 1, 69)
    __byte_store(wbuf, 2, 76)
    __byte_store(wbuf, 3, 76)
    __byte_store(wbuf, 4, 79)
    __byte_store(wbuf, 5, 0)
    __mem_store(wbuf + 8, 0x4142434445464748)
    let wret: i64 = __fwrite(wbuf, 1, 16, fp)
    let c1: i64 = __fclose(fp)
    if wret != 16 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let mode_r: i64 = __malloc(2)
    __byte_store(mode_r, 0, 114)
    __byte_store(mode_r, 1, 0)
    let fp2: i64 = __fopen(path, mode_r)
    if fp2 == 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(16)
    let rret: i64 = __fread(rbuf, 1, 16, fp2)
    let c2: i64 = __fclose(fp2)
    let u: i64 = sys_unlink(path)
    if rret != 16 { print_fail(name); return }
    let b0: i64 = __byte_load(rbuf, 0)
    let b4: i64 = __byte_load(rbuf, 4)
    let v8: i64 = __mem_load(rbuf + 8)
    if b0 == 72 { if b4 == 79 { if v8 == 0x4142434445464748 {
        print_pass(name)
        return
    }}}
    print_fail(name)
}
fn test_fseek_ftell() {
    let name: i64 = mkstr(102, 115, 101, 101, 107, 116, 0)
    let path: i64 = mkpath_tmp(0)
    let mode_w: i64 = __malloc(2)
    __byte_store(mode_w, 0, 119)
    __byte_store(mode_w, 1, 0)
    let fp: i64 = __fopen(path, mode_w)
    if fp == 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let wbuf: i64 = __malloc(32)
    let i: i64 = 0
    while i < 30 { __byte_store(wbuf, i, 65 + i); mut i = i + 1 }
    let wret: i64 = __fwrite(wbuf, 1, 30, fp)
    let sret: i64 = __fseek(fp, 10, 0)
    if sret != 0 {
        let c: i64 = __fclose(fp)
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let pos: i64 = __ftell(fp)
    let c1: i64 = __fclose(fp)
    let u: i64 = sys_unlink(path)
    if pos == 10 { print_pass(name) } else { print_fail(name) }
}
fn test_fopen_nonexistent() {
    let name: i64 = mkstr(102, 111, 112, 110, 111, 110, 0)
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
    let mode_r: i64 = __malloc(2)
    __byte_store(mode_r, 0, 114)
    __byte_store(mode_r, 1, 0)
    let fp: i64 = __fopen(path, mode_r)
    if fp == 0 { print_pass(name) } else { print_fail(name) }
}

// ============================================================
// SECTION 4: Socket operations
// ============================================================
fn build_sockaddr(port_hi: i64, port_lo: i64) (r: i64) {
    let addr: i64 = __malloc(16)
    __byte_store(addr, 0, 2)
    __byte_store(addr, 1, 0)
    __byte_store(addr, 2, port_hi)
    __byte_store(addr, 3, port_lo)
    __byte_store(addr, 4, 127)
    __byte_store(addr, 5, 0)
    __byte_store(addr, 6, 0)
    __byte_store(addr, 7, 1)
    __byte_store(addr, 8, 0)
    __byte_store(addr, 9, 0)
    __byte_store(addr, 10, 0)
    __byte_store(addr, 11, 0)
    __byte_store(addr, 12, 0)
    __byte_store(addr, 13, 0)
    __byte_store(addr, 14, 0)
    __byte_store(addr, 15, 0)
    mut r = addr
}
fn test_socket_create() {
    let name: i64 = mkstr(115, 111, 99, 99, 114, 101, 0)
    let fd: i64 = __socket_create(2, 1, 0)
    if fd >= 0 {
        let c: i64 = sys_close(fd)
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_socket_setsockopt() {
    let name: i64 = mkstr(115, 101, 116, 111, 112, 116, 0)
    let fd: i64 = __socket_create(2, 1, 0)
    if fd < 0 { print_fail(name); return }
    let val: i64 = __malloc(8)
    __mem_store(val, 1)
    let ret: i64 = __socket_setsockopt(fd, 1, 2, val, 4)
    let c: i64 = sys_close(fd)
    if ret == 0 { print_pass(name) } else { print_fail(name) }
}
fn test_socket_getsockopt() {
    let name: i64 = mkstr(103, 101, 116, 111, 112, 116, 0)
    let fd: i64 = __socket_create(2, 1, 0)
    if fd < 0 { print_fail(name); return }
    // Set SO_REUSEADDR=1
    let val: i64 = __malloc(8)
    __mem_store(val, 1)
    let so: i64 = __socket_setsockopt(fd, 1, 2, val, 4)
    // Get SO_REUSEADDR back
    let rval: i64 = __malloc(8)
    __mem_store(rval, 0)
    let rlen: i64 = __malloc(8)
    __mem_store(rlen, 4)
    let ret: i64 = __socket_getsockopt(fd, 1, 2, rval, rlen)
    let c: i64 = sys_close(fd)
    let got: i64 = __mem_load(rval)
    if ret == 0 { if got == 1 { print_pass(name); return } }
    print_fail(name)
}
fn test_socket_bind_listen() {
    let name: i64 = mkstr(98, 105, 110, 100, 108, 115, 0)
    let fd: i64 = __socket_create(2, 1, 0)
    if fd < 0 { print_fail(name); return }
    let val: i64 = __malloc(4)
    __byte_store(val, 0, 1)
    __byte_store(val, 1, 0)
    __byte_store(val, 2, 0)
    __byte_store(val, 3, 0)
    let so: i64 = __socket_setsockopt(fd, 1, 2, val, 4)
    let addr: i64 = build_sockaddr(0x46, 0xB1)
    let ret: i64 = __socket_bind(fd, addr, 16)
    if ret != 0 {
        let c: i64 = sys_close(fd)
        print_fail(name)
        return
    }
    let lret: i64 = __socket_listen(fd, 1)
    let c: i64 = sys_close(fd)
    if lret == 0 { print_pass(name) } else { print_fail(name) }
}
fn test_socket_loopback() {
    let name: i64 = mkstr(108, 111, 111, 112, 98, 107, 0)
    let sfd: i64 = __socket_create(2, 1, 0)
    if sfd < 0 { print_fail(name); return }
    let val: i64 = __malloc(4)
    __byte_store(val, 0, 1)
    __byte_store(val, 1, 0)
    __byte_store(val, 2, 0)
    __byte_store(val, 3, 0)
    let so: i64 = __socket_setsockopt(sfd, 1, 2, val, 4)
    let saddr: i64 = build_sockaddr(0x46, 0xB2)
    let bret: i64 = __socket_bind(sfd, saddr, 16)
    if bret != 0 {
        let c: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    let lret: i64 = __socket_listen(sfd, 1)
    if lret != 0 {
        let c: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    let nb: i64 = __fcntl_set_nonblock(sfd)
    let cfd: i64 = __socket_create(2, 1, 0)
    if cfd < 0 {
        let c: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    let caddr: i64 = build_sockaddr(0x46, 0xB2)
    let cret: i64 = __socket_connect(cfd, caddr, 16)
    let pfds: i64 = __malloc(8)
    __mem_store(pfds, cfd)
    __mem_store(pfds + 4, 0x4)
    __mem_store(pfds + 8, 0)
    let pret: i64 = __poll(pfds, 1, 2000)
    if pret <= 0 {
        let c1: i64 = sys_close(cfd)
        let c2: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    let afd: i64 = __socket_accept(sfd)
    if afd < 0 {
        let c1: i64 = sys_close(cfd)
        let c2: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    let sbuf: i64 = __malloc(8)
    __byte_store(sbuf, 0, 88)
    __byte_store(sbuf, 1, 0)
    let sret: i64 = __socket_send(cfd, sbuf, 1, 0)
    if sret != 1 {
        let c1: i64 = sys_close(afd)
        let c2: i64 = sys_close(cfd)
        let c3: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(8)
    let rret: i64 = __socket_recv(afd, rbuf, 1, 0)
    let c1: i64 = sys_close(afd)
    let c2: i64 = sys_close(cfd)
    let c3: i64 = sys_close(sfd)
    if rret == 1 { if __byte_load(rbuf, 0) == 88 { print_pass(name); return } }
    print_fail(name)
}
fn test_socket_nonblock() {
    let name: i64 = mkstr(115, 111, 99, 110, 98, 108, 0)
    let fd: i64 = __socket_create(2, 1, 0)
    if fd < 0 { print_fail(name); return }
    let ret: i64 = __fcntl_set_nonblock(fd)
    let c: i64 = sys_close(fd)
    if ret == 0 { print_pass(name) } else { print_fail(name) }
}

// ============================================================
// SECTION 5: Non-blocking I/O and poll
// ============================================================
fn test_poll_timeout() {
    let name: i64 = mkstr(112, 111, 108, 108, 116, 111, 0)
    let pfds: i64 = __malloc(8)
    __mem_store(pfds, 999)
    __mem_store(pfds + 4, 0x1)
    __mem_store(pfds + 8, 0)
    let ret: i64 = __poll(pfds, 1, 0)
    if ret >= 0 { print_pass(name) } else { print_fail(name) }
}
fn test_poll_stdin() {
    let name: i64 = mkstr(112, 111, 108, 108, 115, 105, 0)
    let pfds: i64 = __malloc(8)
    __mem_store(pfds, 0)
    __mem_store(pfds + 4, 0x1)
    __mem_store(pfds + 8, 0)
    let ret: i64 = __poll(pfds, 1, 0)
    if ret >= 0 { print_pass(name) } else { print_fail(name) }
}

// ============================================================
// SECTION 6: Region allocator
// ============================================================
fn test_region_basic() {
    let name: i64 = mkstr(114, 101, 103, 98, 97, 115, 0)
    let region: i64 = __region_create(4096)
    if region == 0 { print_fail(name); return }
    let p1: i64 = __region_alloc(region, 64)
    if p1 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    __mem_store(p1, 42)
    __mem_store(p1 + 8, 99)
    let v0: i64 = __mem_load(p1)
    let v1: i64 = __mem_load(p1 + 8)
    let d: i64 = __region_destroy(region)
    if v0 == 42 { if v1 == 99 { print_pass(name); return } }
    print_fail(name)
}
fn test_region_multiple() {
    let name: i64 = mkstr(114, 101, 103, 109, 108, 116, 0)
    let region: i64 = __region_create(4096)
    if region == 0 { print_fail(name); return }
    let p1: i64 = __region_alloc(region, 64)
    let p2: i64 = __region_alloc(region, 64)
    let p3: i64 = __region_alloc(region, 64)
    if p1 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    if p2 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    if p3 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    __mem_store(p1, 11)
    __mem_store(p2, 22)
    __mem_store(p3, 33)
    let v1: i64 = __mem_load(p1)
    let v2: i64 = __mem_load(p2)
    let v3: i64 = __mem_load(p3)
    let d: i64 = __region_destroy(region)
    if v1 == 11 { if v2 == 22 { if v3 == 33 {
        if p1 != p2 { if p2 != p3 { if p1 != p3 {
            print_pass(name); return
        }}}
    }}}
    print_fail(name)
}
fn test_region_reset() {
    let name: i64 = mkstr(114, 101, 103, 114, 115, 116, 0)
    let region: i64 = __region_create(4096)
    if region == 0 { print_fail(name); return }
    let p1: i64 = __region_alloc(region, 64)
    __mem_store(p1, 111)
    let rret: i64 = __region_reset(region)
    if rret != 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    let p2: i64 = __region_alloc(region, 64)
    if p2 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    __mem_store(p2, 222)
    let v: i64 = __mem_load(p2)
    let d: i64 = __region_destroy(region)
    if p1 == p2 { if v == 222 { print_pass(name); return } }
    print_fail(name)
}

// ============================================================
// SECTION 7: Slab allocator
// ============================================================
fn test_slab_basic() {
    let name: i64 = mkstr(115, 108, 97, 98, 98, 97, 0)
    let pool: i64 = __slab_create(64, 16, 8)
    if pool == 0 { print_fail(name); return }
    let p1: i64 = __slab_alloc(pool)
    if p1 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    __mem_store(p1, 42)
    __byte_store(p1, 8, 65)
    let v0: i64 = __mem_load(p1)
    let v1: i64 = __byte_load(p1, 8)
    let f: i64 = __slab_free(pool, p1)
    let d: i64 = __slab_destroy(pool)
    if v0 == 42 { if v1 == 65 { print_pass(name); return } }
    print_fail(name)
}
fn test_slab_reuse() {
    let name: i64 = mkstr(115, 108, 97, 98, 114, 115, 0)
    let pool: i64 = __slab_create(64, 16, 8)
    if pool == 0 { print_fail(name); return }
    let p1: i64 = __slab_alloc(pool)
    let f1: i64 = __slab_free(pool, p1)
    let p2: i64 = __slab_alloc(pool)
    if p2 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    __mem_store(p2, 999)
    let v: i64 = __mem_load(p2)
    let f2: i64 = __slab_free(pool, p2)
    let d: i64 = __slab_destroy(pool)
    if p1 == p2 { if v == 999 { print_pass(name); return } }
    print_fail(name)
}
fn test_slab_multiple() {
    let name: i64 = mkstr(115, 108, 97, 98, 109, 108, 0)
    let pool: i64 = __slab_create(32, 8, 8)
    if pool == 0 { print_fail(name); return }
    let p1: i64 = __slab_alloc(pool)
    let p2: i64 = __slab_alloc(pool)
    let p3: i64 = __slab_alloc(pool)
    if p1 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    if p2 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    if p3 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    __mem_store(p1, 100)
    __mem_store(p2, 200)
    __mem_store(p3, 300)
    let f2: i64 = __slab_free(pool, p2)
    let p4: i64 = __slab_alloc(pool)
    if p4 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    __mem_store(p4, 400)
    let v1: i64 = __mem_load(p1)
    let v3: i64 = __mem_load(p3)
    let v4: i64 = __mem_load(p4)
    let f1: i64 = __slab_free(pool, p1)
    let f3: i64 = __slab_free(pool, p3)
    let f4: i64 = __slab_free(pool, p4)
    let d: i64 = __slab_destroy(pool)
    if v1 == 100 { if v3 == 300 { if v4 == 400 {
        if p4 == p2 { print_pass(name); return }
    }}}
    print_fail(name)
}

// ============================================================
// SECTION 8: String utilities (__str_len, __str_cat, __str_fmt_int,
//           __str_copy, __str_eq, __str_get, __strlen)
// ============================================================
fn test_str_len() {
    let name: i64 = mkstr(115, 116, 114, 108, 101, 110, 0)
    let s: i64 = mkstr(72, 101, 108, 108, 111, 0, 0)
    let len: i64 = __str_len(s)
    if len == 5 { print_pass(name) } else { print_fail(name) }
}
fn test_strlen_builtin() {
    let name: i64 = mkstr(115, 116, 114, 108, 101, 110, 50, 0) // "strlen2"
    let s: i64 = mkstr(87, 111, 114, 108, 100, 0, 0) // "World"
    let len: i64 = __strlen(s)
    if len == 5 { print_pass(name) } else { print_fail(name) }
}
fn test_str_cat() {
    let name: i64 = mkstr(115, 116, 114, 99, 97, 116, 0)
    let s1: i64 = mkstr(102, 111, 111, 0, 0, 0, 0)
    let s2: i64 = mkstr(98, 97, 114, 0, 0, 0, 0)
    let cat: string = __str_cat(s1, s2)
    let b0: i64 = __byte_load(cat, 0)
    let b1: i64 = __byte_load(cat, 1)
    let b2: i64 = __byte_load(cat, 2)
    let b3: i64 = __byte_load(cat, 3)
    let b4: i64 = __byte_load(cat, 4)
    let b5: i64 = __byte_load(cat, 5)
    let b6: i64 = __byte_load(cat, 6)
    if b0 == 102 { if b1 == 111 { if b2 == 111 {
    if b3 == 98 { if b4 == 97 { if b5 == 114 {
    if b6 == 0 { print_pass(name); return }}}}}}}
    print_fail(name)
}
fn test_str_copy() {
    let name: i64 = mkstr(115, 116, 114, 99, 112, 121, 0) // "strcpy"
    let src: i64 = mkstr(104, 101, 108, 108, 111, 0, 0) // "hello"
    let dst: i64 = __malloc(16)
    __byte_store(dst, 0, 0)
    let ret: i64 = __str_copy(dst, src)
    let b0: i64 = __byte_load(dst, 0)
    let b1: i64 = __byte_load(dst, 1)
    let b4: i64 = __byte_load(dst, 4)
    let b5: i64 = __byte_load(dst, 5)
    if b0 == 104 { if b1 == 101 { if b4 == 111 { if b5 == 0 {
        print_pass(name); return
    }}}}
    print_fail(name)
}
fn test_str_eq() {
    let name: i64 = mkstr(115, 116, 114, 101, 113, 95, 0) // "streq_"
    let s1: i64 = mkstr(97, 98, 99, 100, 0, 0, 0) // "abcd"
    let s2: i64 = mkstr(97, 98, 99, 100, 0, 0, 0) // "abcd"
    let s3: i64 = mkstr(97, 98, 99, 101, 0, 0, 0) // "abce"
    let eq1: i64 = __str_eq(s1, s2)
    let eq2: i64 = __str_eq(s1, s3)
    if eq1 == 1 { if eq2 == 0 { print_pass(name); return } }
    print_fail(name)
}
fn test_str_get() {
    let name: i64 = mkstr(115, 116, 114, 103, 101, 116, 0) // "strget"
    let s: i64 = mkstr(65, 66, 67, 68, 0, 0, 0) // "ABCD"
    let c0: i64 = __str_get(s, 0)
    let c1: i64 = __str_get(s, 1)
    let c2: i64 = __str_get(s, 2)
    let c3: i64 = __str_get(s, 3)
    if c0 == 65 { if c1 == 66 { if c2 == 67 { if c3 == 68 {
        print_pass(name); return
    }}}}
    print_fail(name)
}
fn test_str_fmt_int() {
    let name: i64 = mkstr(102, 109, 116, 105, 110, 116, 0)
    let s: string = __str_fmt_int(12345)
    let b0: i64 = __byte_load(s, 0)
    let b1: i64 = __byte_load(s, 1)
    let b2: i64 = __byte_load(s, 2)
    let b3: i64 = __byte_load(s, 3)
    let b4: i64 = __byte_load(s, 4)
    let b5: i64 = __byte_load(s, 5)
    if b0 == 49 { if b1 == 50 { if b2 == 51 { if b3 == 52 { if b4 == 53 {
    if b5 == 0 { print_pass(name); return }}}}}}
    print_fail(name)
}
fn test_str_fmt_neg() {
    let name: i64 = mkstr(102, 109, 116, 110, 101, 103, 0)
    let s: string = __str_fmt_int(0 - 42)
    let b0: i64 = __byte_load(s, 0)
    let b1: i64 = __byte_load(s, 1)
    let b2: i64 = __byte_load(s, 2)
    let b3: i64 = __byte_load(s, 3)
    if b0 == 45 { if b1 == 52 { if b2 == 50 { if b3 == 0 {
        print_pass(name); return
    }}}}
    print_fail(name)
}
fn test_str_fmt_zero() {
    let name: i64 = mkstr(102, 109, 116, 122, 114, 111, 0)
    let s: string = __str_fmt_int(0)
    let b0: i64 = __byte_load(s, 0)
    let b1: i64 = __byte_load(s, 1)
    if b0 == 48 { if b1 == 0 { print_pass(name); return } }
    print_fail(name)
}

// ============================================================
// SECTION 9: Memory operations (byte, mem64, large alloc, reuse)
// ============================================================
fn test_byte_all_values() {
    let name: i64 = mkstr(98, 121, 116, 101, 97, 108, 0)
    let buf: i64 = __malloc(256)
    let i: i64 = 0
    while i < 256 { __byte_store(buf, i, i); mut i = i + 1 }
    let ok: i64 = 1
    let j: i64 = 0
    while j < 256 { if __byte_load(buf, j) != j { mut ok = 0 }; mut j = j + 1 }
    __free(buf)
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}
fn test_mem64_edges() {
    let name: i64 = mkstr(109, 54, 52, 101, 100, 103, 0)
    let p: i64 = __malloc(64)
    __mem_store(p, 0)
    __mem_store(p + 8, 1)
    __mem_store(p + 16, 0 - 1)
    __mem_store(p + 24, 9223372036854775807)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 8)
    let v2: i64 = __mem_load(p + 16)
    let v3: i64 = __mem_load(p + 24)
    __free(p)
    if v0 == 0 { if v1 == 1 { if v2 == 0 - 1 { if v3 == 9223372036854775807 {
        print_pass(name); return
    }}}}
    print_fail(name)
}
fn test_large_alloc() {
    let name: i64 = mkstr(108, 97, 114, 103, 101, 97, 0)
    let p: i64 = __malloc(1048576)
    if p == 0 { print_fail(name); return }
    __mem_store(p, 42)
    __mem_store(p + 1048570, 99)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 1048570)
    __free(p)
    if v0 == 42 { if v1 == 99 { print_pass(name); return } }
    print_fail(name)
}
fn test_malloc_reuse() {
    let name: i64 = mkstr(109, 97, 108, 108, 114, 115, 0)
    let p1: i64 = __malloc(64)
    __mem_store(p1, 111)
    __free(p1)
    let p2: i64 = __malloc(64)
    __mem_store(p2, 222)
    let v: i64 = __mem_load(p2)
    __free(p2)
    if v == 222 { print_pass(name) } else { print_fail(name) }
}

// ============================================================
// SECTION 10: bf16 and f32 operations
// ============================================================
fn test_bf16_roundtrip() {
    let name: i64 = mkstr(98, 102, 49, 54, 114, 116, 0)
    let buf: i64 = __malloc(8)
    __store_bf16(buf, 3.5)
    // a bf16 is 2 bytes in memory: it is read back with __mem_load_bf16
    let val: f32 = __mem_load_bf16(buf)
    if val * 1000.0 == 3500.0 { print_pass(name) } else { print_fail(name) }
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
    if sum * 100.0 == 1000.0 { print_pass(name) } else { print_fail(name) }
}
fn test_mem_load_bf16() {
    let name: i64 = mkstr(98, 102, 108, 100, 95, 95, 0) // "bfld__"
    let buf: i64 = __malloc(8)
    // Store 3.5 as bf16, then load it back via __mem_load_bf16
    __store_bf16(buf, 3.5)
    let val: f32 = __mem_load_bf16(buf)
    // bf16 has limited precision; 3.5 is exact in bf16
    if val * 10.0 == 35.0 { print_pass(name) } else { print_fail(name) }
}
fn test_bf16_negative() {
    let name: i64 = mkstr(98, 102, 49, 54, 110, 101, 103, 0) // "bf16neg"
    let buf: i64 = __malloc(8)
    __store_bf16(buf, 0 - 2.5)
    let val: f32 = __mem_load_bf16(buf)
    if val * 10.0 == 0 - 25.0 { print_pass(name) } else { print_fail(name) }
}

// ============================================================
// SECTION 11: Math builtins (__sqrtf, __expf, __tanhf, __sinf, __cosf, etc.)
// ============================================================
fn test_sqrtf() {
    let name: i64 = mkstr(115, 113, 114, 116, 102, 95, 0) // "sqrtf_"
    let val: f32 = __sqrtf(16.0)
    if val == 4.0 { print_pass(name) } else { print_fail(name) }
}
fn test_sqrtf_zero() {
    let name: i64 = mkstr(115, 113, 114, 48, 95, 95, 0) // "sqr0__"
    let val: f32 = __sqrtf(0.0)
    if val == 0.0 { print_pass(name) } else { print_fail(name) }
}
fn test_fabsf() {
    let name: i64 = mkstr(102, 97, 98, 115, 102, 95, 0) // "fabsf_"
    let val: f32 = __fabsf(0 - 5.5)
    if val == 5.5 { print_pass(name) } else { print_fail(name) }
}
fn test_expf() {
    let name: i64 = mkstr(101, 120, 112, 102, 95, 95, 0) // "expf__"
    let val: f32 = __expf(0.0)
    // exp(0) = 1.0
    if val == 1.0 { print_pass(name) } else { print_fail(name) }
}
fn test_tanhf() {
    let name: i64 = mkstr(116, 97, 110, 104, 102, 95, 0) // "tanhf_"
    let val: f32 = __tanhf(0.0)
    // tanh(0) = 0.0
    if val == 0.0 { print_pass(name) } else { print_fail(name) }
}
fn test_sinf() {
    let name: i64 = mkstr(115, 105, 110, 102, 95, 95, 0) // "sinf__"
    let val: f32 = __sinf(0.0)
    if val == 0.0 { print_pass(name) } else { print_fail(name) }
}
fn test_cosf() {
    let name: i64 = mkstr(99, 111, 115, 102, 95, 95, 0) // "cosf__"
    let val: f32 = __cosf(0.0)
    if val == 1.0 { print_pass(name) } else { print_fail(name) }
}

// ============================================================
// SECTION 12: __alloca and __prefetch
// ============================================================
fn test_alloca() {
    let name: i64 = mkstr(97, 108, 108, 111, 99, 97, 0) // "alloca"
    let p: i64 = __alloca(64)
    __mem_store(p, 42)
    __byte_store(p, 8, 65)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __byte_load(p, 8)
    if v0 == 42 { if v1 == 65 { print_pass(name); return } }
    print_fail(name)
}
fn test_prefetch() {
    let name: i64 = mkstr(112, 114, 101, 102, 101, 116, 0) // "prefet"
    let p: i64 = __malloc(64)
    __mem_store(p, 123)
    // __prefetch should not crash and returns void
    __prefetch(p)
    let v: i64 = __mem_load(p)
    __free(p)
    if v == 123 { print_pass(name) } else { print_fail(name) }
}

// ============================================================
// SECTION 13: sys_read while-loop accumulation regression tests
// These tests specifically target the bug where sys_read in a while
// loop corrupts data when __mem_load/__mem_store are used for position
// counters in large programs.
// ============================================================

// Test: Write known data, then read it back in a single sys_read call
fn test_read_single_call() {
    let name: i64 = mkstr(114, 100, 115, 105, 110, 103, 0) // "rdsing"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    // Write 100 bytes: 0, 1, 2, ..., 99
    let wbuf: i64 = __malloc(100)
    let i: i64 = 0
    while i < 100 { __byte_store(wbuf, i, i); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 100)
    let c1: i64 = sys_close(fd)
    if wret != 100 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Read back in a single call
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(100)
    let rret: i64 = sys_read(fd2, rbuf, 100)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if rret != 100 { print_fail(name); return }
    // Verify every byte
    let ok: i64 = 1
    let j: i64 = 0
    while j < 100 { if __byte_load(rbuf, j) != j { mut ok = 0 }; mut j = j + 1 }
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

// Test: Write known data, read with a while-loop accumulation pattern
// using a LOCAL variable for the counter (like forward_ple)
fn test_read_while_local() {
    let name: i64 = mkstr(114, 100, 119, 108, 99, 108, 0) // "rdwlcl"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(200)
    let i: i64 = 0
    while i < 200 { __byte_store(wbuf, i, 200 - i); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 200)
    let c1: i64 = sys_close(fd)
    if wret != 200 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Read with while loop using local variable
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(200)
    let target: i64 = 200
    let total: i64 = 0
    while total < target {
        let cur: i64 = total
        let n: i64 = sys_read(fd2, rbuf + cur, target - cur)
        if n <= 0 { mut total = target }
        else { mut total = total + n }
    }
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    // Verify every byte
    let ok: i64 = 1
    let j: i64 = 0
    while j < 200 { if __byte_load(rbuf, j) != (200 - j) { mut ok = 0 }; mut j = j + 1 }
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

// Test: Write known data, read with a while-loop accumulation pattern
// using HEAP-ALLOCATED counter via __mem_load/__mem_store (like st_load_bf16_to_f32)
fn test_read_while_heap() {
    let name: i64 = mkstr(114, 100, 119, 104, 101, 97, 0) // "rdwhea"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(300)
    let i: i64 = 0
    while i < 300 { __byte_store(wbuf, i, (i * 7) % 256); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 300)
    let c1: i64 = sys_close(fd)
    if wret != 300 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Read with while loop using heap counter
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(300)
    let total_ptr: i64 = __malloc(8)
    __mem_store(total_ptr, 0)
    let target: i64 = 300
    while __mem_load(total_ptr) < target {
        let cur: i64 = __mem_load(total_ptr)
        let n: i64 = sys_read(fd2, rbuf + cur, target - cur)
        if n <= 0 { __mem_store(total_ptr, target) }
        else {
            let prev: i64 = __mem_load(total_ptr)
            __mem_store(total_ptr, prev + n)
        }
    }
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    // Verify every byte
    let ok: i64 = 1
    let j: i64 = 0
    while j < 300 { if __byte_load(rbuf, j) != ((j * 7) % 256) { mut ok = 0 }; mut j = j + 1 }
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

// Test: Write binary data with mem_store, read back with while loop
fn test_read_while_mem64() {
    let name: i64 = mkstr(114, 100, 119, 109, 54, 52, 0) // "rdwm64"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    // Write 10 i64 values
    let wbuf: i64 = __malloc(80)
    let i: i64 = 0
    while i < 10 { __mem_store(wbuf + i * 8, (i + 1) * 1000); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 80)
    let c1: i64 = sys_close(fd)
    if wret != 80 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Read with while loop using heap counter
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(80)
    let total_ptr: i64 = __malloc(8)
    __mem_store(total_ptr, 0)
    let target: i64 = 80
    while __mem_load(total_ptr) < target {
        let cur: i64 = __mem_load(total_ptr)
        let n: i64 = sys_read(fd2, rbuf + cur, target - cur)
        if n <= 0 { __mem_store(total_ptr, target) }
        else {
            let prev: i64 = __mem_load(total_ptr)
            __mem_store(total_ptr, prev + n)
        }
    }
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    // Verify i64 values
    let ok: i64 = 1
    let j: i64 = 0
    while j < 10 {
        let v: i64 = __mem_load(rbuf + j * 8)
        if v != (j + 1) * 1000 { mut ok = 0 }
        mut j = j + 1
    }
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

// Test: Write data, lseek to offset, then read with while loop
fn test_lseek_then_while_read() {
    let name: i64 = mkstr(108, 115, 114, 100, 119, 108, 0) // "lsrdwl"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    // Write 500 bytes
    let wbuf: i64 = __malloc(500)
    let i: i64 = 0
    while i < 500 { __byte_store(wbuf, i, (i + 3) % 256); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 500)
    let c1: i64 = sys_close(fd)
    if wret != 500 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Seek to offset 50, read 100 bytes with while loop
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let sret: i64 = sys_lseek(fd2, 50, 0)
    if sret != 50 {
        let c2: i64 = sys_close(fd2)
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(100)
    let total_ptr: i64 = __malloc(8)
    __mem_store(total_ptr, 0)
    let target: i64 = 100
    while __mem_load(total_ptr) < target {
        let cur: i64 = __mem_load(total_ptr)
        let n: i64 = sys_read(fd2, rbuf + cur, target - cur)
        if n <= 0 { __mem_store(total_ptr, target) }
        else {
            let prev: i64 = __mem_load(total_ptr)
            __mem_store(total_ptr, prev + n)
        }
    }
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    // Verify: byte at position j should be (50 + j + 3) % 256
    let ok: i64 = 1
    let j: i64 = 0
    while j < 100 {
        let expected: i64 = (53 + j) % 256
        if __byte_load(rbuf, j) != expected { mut ok = 0 }
        mut j = j + 1
    }
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

// Test: Multiple sequential reads from same file with lseek
fn test_multi_lseek_read() {
    let name: i64 = mkstr(109, 108, 115, 114, 100, 95, 0) // "mlsrd_"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(256)
    let i: i64 = 0
    while i < 256 { __byte_store(wbuf, i, i); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 256)
    let c1: i64 = sys_close(fd)
    if wret != 256 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Open and read at different offsets
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Read at offset 10
    let s1: i64 = sys_lseek(fd2, 10, 0)
    let b1: i64 = __malloc(4)
    let r1: i64 = sys_read(fd2, b1, 1)
    let v1: i64 = __byte_load(b1, 0)
    // Read at offset 200
    let s2: i64 = sys_lseek(fd2, 200, 0)
    let b2: i64 = __malloc(4)
    let r2: i64 = sys_read(fd2, b2, 1)
    let v2: i64 = __byte_load(b2, 0)
    // Read at offset 0
    let s3: i64 = sys_lseek(fd2, 0, 0)
    let b3: i64 = __malloc(4)
    let r3: i64 = sys_read(fd2, b3, 1)
    let v3: i64 = __byte_load(b3, 0)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if v1 == 10 { if v2 == 200 { if v3 == 0 { print_pass(name); return } } }
    print_fail(name)
}

// Test: Write and read back bf16 data with while loop
fn test_bf16_read_while() {
    let name: i64 = mkstr(98, 102, 49, 54, 114, 100, 119, 0) // "bf16rdw"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    // Write 20 bf16 values
    let wbuf: i64 = __malloc(40)
    let i: i64 = 0
    while i < 20 { __store_bf16(wbuf + i * 2, (i + 1) * 1.0); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 40)
    let c1: i64 = sys_close(fd)
    if wret != 40 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Read with while loop
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(40)
    let total_ptr: i64 = __malloc(8)
    __mem_store(total_ptr, 0)
    let target: i64 = 40
    while __mem_load(total_ptr) < target {
        let cur: i64 = __mem_load(total_ptr)
        let n: i64 = sys_read(fd2, rbuf + cur, target - cur)
        if n <= 0 { __mem_store(total_ptr, target) }
        else {
            let prev: i64 = __mem_load(total_ptr)
            __mem_store(total_ptr, prev + n)
        }
    }
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    // Verify bf16 values
    let ok: i64 = 1
    let j: i64 = 0
    while j < 20 {
        let val: f32 = __mem_load_bf16(rbuf + j * 2)
        let expected: f32 = (j + 1) * 1.0
        if val != expected { mut ok = 0 }
        mut j = j + 1
    }
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

// Test: Large write/read with while loop (1000 bytes)
fn test_large_while_read() {
    let name: i64 = mkstr(108, 114, 100, 119, 108, 95, 0) // "lrdwl_"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(1000)
    let i: i64 = 0
    while i < 1000 { __byte_store(wbuf, i, (i * 3) % 256); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 1000)
    let c1: i64 = sys_close(fd)
    if wret != 1000 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Read with while loop using local variable
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(1000)
    let target: i64 = 1000
    let total: i64 = 0
    while total < target {
        let cur: i64 = total
        let n: i64 = sys_read(fd2, rbuf + cur, target - cur)
        if n <= 0 { mut total = target }
        else { mut total = total + n }
    }
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    let ok: i64 = 1
    let j: i64 = 0
    while j < 1000 { if __byte_load(rbuf, j) != ((j * 3) % 256) { mut ok = 0 }; mut j = j + 1 }
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

// ===== Main =====
fn main(argc: i32, argv: i64) (r: i32) {
    detect_platform()
    let hdr: i64 = mkstr(83, 89, 83, 86, 54, 0, 0) // "SYSV6"
    print_str(hdr)
    print_nl()
    let plat: i64 = mkstr(80, 108, 97, 116, 58, 32, 0) // "Plat: "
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

    // Section 1: File I/O
    let s1: i64 = mkstr(70, 105, 108, 101, 32, 73, 0)
    let s1b: i64 = mkstr(47, 79, 58, 0, 0, 0, 0)
    print_str(s1)
    print_str(s1b)
    print_nl()
    test_file_roundtrip()
    test_lseek_read()
    test_lseek_end()
    test_write_stdout()
    print_nl()

    // Section 2: Error handling
    let s2: i64 = mkstr(69, 114, 114, 111, 114, 115, 0)
    print_str(s2)
    print_nl()
    test_read_invalid_fd()
    test_write_invalid_fd()
    test_close_invalid()
    test_open_nonexistent()
    print_nl()

    // Section 3: libc file I/O
    let s3: i64 = mkstr(108, 105, 98, 99, 32, 70, 0)
    let s3b: i64 = mkstr(73, 47, 79, 58, 0, 0, 0)
    print_str(s3)
    print_str(s3b)
    print_nl()
    test_fopen_fclose()
    test_fwrite_fread()
    test_fseek_ftell()
    test_fopen_nonexistent()
    print_nl()

    // Section 4: Socket operations
    let s4: i64 = mkstr(83, 111, 99, 107, 101, 116, 0)
    print_str(s4)
    print_nl()
    test_socket_create()
    test_socket_setsockopt()
    test_socket_getsockopt()
    test_socket_bind_listen()
    test_socket_loopback()
    test_socket_nonblock()
    print_nl()

    // Section 5: Non-blocking I/O
    let s5: i64 = mkstr(78, 98, 108, 111, 99, 107, 0)
    print_str(s5)
    print_nl()
    test_poll_timeout()
    test_poll_stdin()
    print_nl()

    // Section 6: Region allocator
    let s6: i64 = mkstr(82, 101, 103, 105, 111, 110, 0)
    print_str(s6)
    print_nl()
    test_region_basic()
    test_region_multiple()
    test_region_reset()
    print_nl()

    // Section 7: Slab allocator
    let s7: i64 = mkstr(83, 108, 97, 98, 32, 32, 0)
    print_str(s7)
    print_nl()
    test_slab_basic()
    test_slab_reuse()
    test_slab_multiple()
    print_nl()

    // Section 8: String utilities
    let s8: i64 = mkstr(83, 116, 114, 105, 110, 103, 0)
    print_str(s8)
    print_nl()
    test_str_len()
    test_strlen_builtin()
    test_str_cat()
    test_str_copy()
    test_str_eq()
    test_str_get()
    test_str_fmt_int()
    test_str_fmt_neg()
    test_str_fmt_zero()
    print_nl()

    // Section 9: Memory regression
    let s9: i64 = mkstr(77, 101, 109, 111, 114, 121, 0)
    print_str(s9)
    print_nl()
    test_byte_all_values()
    test_mem64_edges()
    test_large_alloc()
    test_malloc_reuse()
    print_nl()

    // Section 10: bf16 and f32 operations
    let s10: i64 = mkstr(98, 102, 49, 54, 47, 102, 0) // "bf16/f"
    let s10b: i64 = mkstr(51, 50, 58, 0, 0, 0, 0) // "32:"
    print_str(s10)
    print_str(s10b)
    print_nl()
    test_bf16_roundtrip()
    test_f32_array()
    test_mem_load_bf16()
    test_bf16_negative()
    print_nl()

    // Section 11: Math builtins
    let s11: i64 = mkstr(77, 97, 116, 104, 32, 32, 0) // "Math  "
    print_str(s11)
    print_nl()
    test_sqrtf()
    test_sqrtf_zero()
    test_fabsf()
    test_expf()
    test_tanhf()
    test_sinf()
    test_cosf()
    print_nl()

    // Section 12: __alloca and __prefetch
    let s12: i64 = mkstr(65, 108, 108, 111, 99, 47, 0) // "Alloc/"
    let s12b: i64 = mkstr(80, 114, 101, 102, 58, 0, 0) // "Pref:"
    print_str(s12)
    print_str(s12b)
    print_nl()
    test_alloca()
    test_prefetch()
    print_nl()

    // Section 13: sys_read while-loop regression
    let s13: i64 = mkstr(82, 101, 97, 100, 76, 111, 0) // "ReadLo"
    let s13b: i64 = mkstr(111, 112, 58, 0, 0, 0, 0) // "op:"
    print_str(s13)
    print_str(s13b)
    print_nl()
    test_read_single_call()
    test_read_while_local()
    test_read_while_heap()
    test_read_while_mem64()
    test_lseek_then_while_read()
    test_multi_lseek_read()
    test_bf16_read_while()
    test_large_while_read()
    print_nl()

    // Summary
    let sep: i64 = mkstr(45, 45, 45, 0, 0, 0, 0)
    print_str(sep)
    print_nl()
    let pl: i64 = mkstr(80, 97, 115, 115, 58, 32, 0) // "Pass: "
    print_str(pl)
    print_int(g_pass_count)
    print_nl()
    let fl: i64 = mkstr(70, 97, 105, 108, 58, 32, 0) // "Fail: "
    print_str(fl)
    print_int(g_fail_count)
    print_nl()
    if g_fail_count == 0 {
        let ap: i64 = mkstr(65, 76, 76, 32, 80, 65, 83) // "ALL PAS"
        let ap2: i64 = mkstr(83, 0, 0, 0, 0, 0, 0) // "S"
        print_str(ap)
        print_str(ap2)
        print_nl()
    }
    mut r = 0
}
